local label = {}
local state_fields = { "base", "stack", "pr", "written" }
local label_fields = { renamed = true }
for _, key in ipairs(state_fields) do
    label_fields[key] = true
end
local purpose_field = { purpose = true }
local invalid_session = "session must be a stable Rex session ID"

local function command(argv)
    return assert(rex.exec(argv))
end

local function checked_command(argv)
    local result = command(argv)
    assert(result.ok, argv[1] .. " failed: " .. result.stderr)
end

local function acquire_lock(path)
    local result
    for attempt = 0, 10 do
        if attempt > 0 then
            checked_command({ "sleep", "0.05" })
        end
        result = command({ "mkdir", "-m", "700", path })
        if result.ok then
            return
        end
    end
    if command({ "test", "-d", path }).ok then
        error("session label is locked: " .. path, 0)
    end
    error("cannot lock " .. path .. ": " .. result.stderr, 0)
end

-- Rex's Lua JSON tables lose nulls and cannot distinguish empty arrays
-- from empty objects. Keep other writers' members in their original JSON,
-- dropping the members named in `owned`.
-- The input has already been validated by rex.json.decode.
local function other_members(contents, owned)
    local members = {}
    local cursor = contents:find("{", 1, true) + 1
    local start = cursor
    local colon
    local depth = 0
    local quoted = false
    while cursor <= #contents do
        local character = contents:sub(cursor, cursor)
        if quoted then
            if character == "\\" then
                cursor = cursor + 1
            elseif character == '"' then
                quoted = false
            end
        elseif character == '"' then
            quoted = true
        elseif character == ":" and depth == 0 then
            colon = cursor
        elseif depth == 0 and (character == "," or character == "}") then
            if colon then
                local key = assert(rex.json.decode(contents:sub(start, colon - 1)))
                if not owned[key] then
                    members[#members + 1] = contents:sub(start, cursor - 1)
                end
            end
            start = cursor + 1
            colon = nil
        elseif character == "{" or character == "[" then
            depth = depth + 1
        elseif character == "}" or character == "]" then
            depth = depth - 1
        end
        cursor = cursor + 1
    end
    return members
end

local function check_state_fields(document, path)
    for _, key in ipairs(state_fields) do
        local value = document[key]
        if value ~= nil and type(value) ~= "string" then
            error("invalid label state field " .. key .. " in " .. path, 0)
        end
    end
end

local function read_document(path)
    local file, open_error = io.open(path, "rb")
    if not file then
        local exists = command({ "test", "-e", path })
        local symlink = command({ "test", "-L", path })
        if exists.code == 1 and symlink.code == 1 then
            return nil
        end
        error(open_error, 0)
    end
    local contents, read_error = file:read("*a")
    local closed, close_error = file:close()
    assert(contents, read_error)
    assert(closed, close_error)
    assert(contents:match("^%s*{"), "label state must be a JSON object: " .. path)
    local decoded, decode_error = rex.json.decode(contents)
    assert(type(decoded) == "table", decode_error or "invalid label state: " .. path)
    check_state_fields(decoded, path)
    if type(decoded.state) == "table" then
        check_state_fields(decoded.state, path)
    end
    return decoded, contents
end

local function write_file(path, contents)
    local file = assert(io.open(path, "wb"))
    local written, write_error = file:write(contents)
    local closed, close_error = file:close()
    assert(written, write_error)
    assert(closed, close_error)
end

local function write_document(path, state, members)
    local contents = assert(rex.json.encode(state))
    if members and #members > 0 then
        contents = contents:sub(1, -2) .. "," .. table.concat(members, ",") .. "}"
    end
    write_file(path, contents)
end

local function check_view(view, session_id)
    assert(type(view.label) == "string", "Rex returned no label for " .. session_id)
    return view
end

local function icon_prefix(state)
    return (state.stack or "") .. (state.pr or "")
end

-- Rex trims Unicode White_Space at both ends before applying the label.
local unicode_space = {
    ["\194\133"] = true, ["\194\160"] = true, ["\225\154\128"] = true,
    ["\226\128\168"] = true, ["\226\128\169"] = true, ["\226\128\175"] = true,
    ["\226\129\159"] = true, ["\227\128\128"] = true,
}
for byte = 128, 138 do
    unicode_space[string.char(226, 128, byte)] = true
end

local function trim_label(label)
    local first, last
    for start, character, finish in label:gmatch("()([%z\1-\255][\128-\191]*)()") do
        if not unicode_space[character] and not character:match("^%s$") then
            first = first or start
            last = finish - 1
        end
    end
    return first and label:sub(first, last) or ""
end

local function composed_label(state)
    local prefix = icon_prefix(state)
    local base = trim_label(state.base)
    return trim_label(prefix == "" and base or (prefix .. " " .. base))
end

local function replace_document(staged, destination, document, members)
    write_document(staged, document, members)
    assert(os.rename(staged, destination))
end

local function applied_state(pending, live)
    local state = pending.state
    if state.written ~= "" then
        if pending.revision ~= nil or state.written == live.label then
            return state
        end
    elseif pending.revision ~= nil and pending.revision == live.revision then
        -- Only Rex knows the generated default. An equal revision identifies it.
        state.written = live.label
        return state
    end
end

local function update_locked(path, staged, target, slot, value)
    local decoded, contents = read_document(path)
    local state = {}
    for key in pairs(label_fields) do
        state[key] = decoded and decoded[key]
    end
    local members = contents and other_members(contents, label_fields)
    local pending_path = path .. ".pending"
    local pending = read_document(pending_path)
    local live, view_error = rex.session.view(target)
    if not live and tostring(view_error):find("stream is not attached to session " .. target.session_id, 1, true) then
        local attached = assert(rex.session.attach(target))
        target.attached_here = true
        live = attached.view
    end
    check_view(assert(live, view_error), target.session_id)

    if pending then
        local recovered = applied_state(pending, live)
        if recovered then
            replace_document(staged, path, recovered, members)
            state = recovered
        end
        checked_command({ "rm", "-f", pending_path })
    end

    local was_default = state.written == live.label and state.base ~= nil and composed_label(state) == ""
    if state.written ~= nil and trim_label(state.written) ~= live.label then
        local prefix = icon_prefix(state)
        state.base = live.label
        if prefix ~= "" and live.label:sub(1, #prefix) == prefix then
            state.base = live.label:sub(#prefix + 1)
            if state.base:sub(1, 1) == " " then
                state.base = state.base:sub(2)
            end
        end
        state.renamed = true
    elseif state.base == nil then
        state.base = live.label
    end

    value = trim_label(value)
    if slot == "base" then
        if not state.renamed then
            state.base = value
        end
    else
        state[slot] = value ~= "" and value or nil
    end

    local composed = composed_label(state)
    state.written = composed == "" and was_default and live.label or composed
    if state.written == live.label then
        replace_document(staged, path, state, members)
        return
    end

    -- Publish the intent before calling Rex and keep it across failed reads or renames.
    pending = { state = state }
    replace_document(staged, pending_path, pending)
    local result = assert(rex.session.set_label({ session_id = target.session_id, label = composed }))
    pending.revision = result.revision
    replace_document(staged, pending_path, pending)
    local updated = check_view(assert(rex.session.view({ session_id = target.session_id })), target.session_id)
    local applied = assert(applied_state(pending, updated), "Rex default label could not be confirmed")
    replace_document(staged, path, applied, members)
    checked_command({ "rm", "-f", pending_path })
end

local function stable_session(session_id)
    return type(session_id) == "string" and session_id:match("^[%w_:%-.]+$") ~= nil
        and session_id ~= "." and session_id ~= ".."
end

-- Runs `change(path, staged, target)` while holding the session's directory lock.
-- `change` stages the replacement record at `staged` and renames it over `path`.
local function with_lock(session_id, change)
    local home = os.getenv("HOME")
    if not home or home == "" then
        return nil, "HOME is required to locate Rex label state"
    end

    local directory = home .. "/.local/state/rex/labels"
    local path = directory .. "/" .. session_id .. ".json"
    local lock = path .. ".lock"
    local staged = lock .. "/pending.json"
    local target = { session_id = session_id }
    local locked = false
    local ok, change_error = pcall(function()
        checked_command({ "mkdir", "-p", "-m", "700", directory })
        acquire_lock(lock)
        locked = true
        change(path, staged, target)
    end)

    local function record_cleanup(cleaned, cleanup_error)
        if not cleaned then
            change_error = ok and tostring(cleanup_error) or (tostring(change_error) .. "\n" .. tostring(cleanup_error))
            ok = false
        end
    end
    if target.attached_here then
        record_cleanup(pcall(function()
            assert(rex.session.detach({ session_id = session_id }))
        end))
    end
    if locked then
        record_cleanup(pcall(checked_command, { "rm", "-f", staged }))
        record_cleanup(pcall(checked_command, { "rmdir", lock }))
    end
    if not ok then
        return nil, tostring(change_error)
    end
    return true
end

function label.update(session_id, slot, value)
    if not stable_session(session_id) then
        return nil, invalid_session
    end
    if slot ~= "stack" and slot ~= "pr" and slot ~= "base" then
        return nil, "slot must be stack, pr, or base"
    end
    if type(value) ~= "string" then
        return nil, "value must be a string (use --args with JSON for numeric or boolean text)"
    end
    return with_lock(session_id, function(path, staged, target)
        update_locked(path, staged, target, slot, value)
    end)
end

-- Replaces only the record's `purpose` member with `purpose_json`, a JSON
-- value kept as its original text. Label slots and other members are kept.
function label.publish_purpose(session_id, purpose_json)
    if not stable_session(session_id) then
        return nil, invalid_session
    end
    if type(purpose_json) ~= "string" then
        return nil, "purpose must be JSON text"
    end
    local _, decode_error = rex.json.decode(purpose_json)
    if decode_error then
        return nil, "purpose must be JSON text: " .. tostring(decode_error)
    end
    return with_lock(session_id, function(path, staged)
        local _, contents = read_document(path)
        local members = contents and other_members(contents, purpose_field) or {}
        members[#members + 1] = '"purpose":' .. purpose_json
        write_file(staged, "{" .. table.concat(members, ",") .. "}")
        assert(os.rename(staged, path))
    end)
end

if ... == "label" then
    return label
end

local args = rex.args or {}
local ok, update_error = label.update(args.session, args.slot, args.value)
if not ok then
    error(update_error, 0)
end
