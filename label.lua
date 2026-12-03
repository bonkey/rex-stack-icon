local label = {}
local label_fields = { base = true, stack = true, pr = true, written = true, renamed = true }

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
-- from empty objects. Keep other plugins' members in their original JSON.
-- The input has already been validated by rex.json.decode.
local function other_members(contents)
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
                if not label_fields[key] then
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

local function read_state(path)
    local file, open_error = io.open(path, "rb")
    if not file then
        local exists = command({ "test", "-e", path })
        local symlink = command({ "test", "-L", path })
        if exists.code == 1 and symlink.code == 1 then
            return {}, {}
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
    local state = {}
    for key in pairs(label_fields) do
        state[key] = decoded[key]
    end
    return state, other_members(contents)
end

local function stage_state(path, state, members)
    local contents = assert(rex.json.encode(state))
    if #members > 0 then
        contents = contents:sub(1, -2) .. "," .. table.concat(members, ",") .. "}"
    end
    local file = assert(io.open(path, "wb"))
    local written, write_error = file:write(contents)
    local closed, close_error = file:close()
    assert(written, write_error)
    assert(closed, close_error)
end

local function view_session(session_id)
    local view = assert(rex.session.view({ session_id = session_id }))
    assert(type(view.label) == "string", "Rex returned no label for " .. session_id)
    return view
end

local function icon_prefix(state)
    return (state.stack or "") .. (state.pr or "")
end

local function update_locked(path, pending_path, session_id, slot, value)
    local state, members = read_state(path)
    local live = view_session(session_id)
    if state.written ~= nil and state.written ~= live.label then
        local prefix = icon_prefix(state)
        local separator = prefix .. " "
        state.base = live.label
        if prefix ~= "" and live.label:sub(1, #separator) == separator then
            state.base = live.label:sub(#separator + 1)
        end
        state.renamed = true
    elseif state.base == nil then
        state.base = live.label
    end

    if slot == "base" then
        if not state.renamed then
            state.base = value
        end
    else
        state[slot] = value ~= "" and value or nil
    end

    local prefix = icon_prefix(state)
    local composed = prefix ~= "" and (prefix .. " " .. state.base) or state.base
    state.written = composed
    stage_state(pending_path, state, members)

    if composed ~= live.label then
        local result = assert(rex.session.set_label({ session_id = session_id, label = composed }))
        -- The server can trim whitespace or restore its default for a blank label.
        -- A newer revision may contain a manual rename for the next update to handle.
        local updated = view_session(session_id)
        if updated.label ~= composed and (result.revision == nil or result.revision == updated.revision) then
            state.written = updated.label
            stage_state(pending_path, state, members)
        end
    end

    assert(os.rename(pending_path, path))
end

function label.update(session_id, slot, value)
    if type(session_id) ~= "string" or not session_id:match("^[%w_:%-.]+$")
        or session_id == "." or session_id == ".." then
        return nil, "session must be a stable Rex session ID"
    end
    if slot ~= "stack" and slot ~= "pr" and slot ~= "base" then
        return nil, "slot must be stack, pr, or base"
    end
    if type(value) ~= "string" then
        return nil, "value must be a string (use --args with JSON for numeric or boolean text)"
    end
    local home = os.getenv("HOME")
    if not home or home == "" then
        return nil, "HOME is required to locate Rex label state"
    end

    local directory = home .. "/.local/state/rex/labels"
    local path = directory .. "/" .. session_id .. ".json"
    local lock = path .. ".lock"
    local pending = lock .. "/pending.json"
    local locked = false
    local ok, update_error = pcall(function()
        checked_command({ "mkdir", "-p", "-m", "700", directory })
        acquire_lock(lock)
        locked = true
        update_locked(path, pending, session_id, slot, value)
    end)

    if locked then
        local released, release_error = pcall(function()
            local removed, remove_error = pcall(checked_command, { "rm", "-f", pending })
            checked_command({ "rmdir", lock })
            assert(removed, remove_error)
        end)
        if not released then
            if not ok then
                return nil, tostring(update_error) .. "\n" .. tostring(release_error)
            end
            return nil, tostring(release_error)
        end
    end
    if not ok then
        return nil, tostring(update_error)
    end
    return true
end

if ... == "label" then
    return label
end

local args = rex.args or {}
local ok, update_error = label.update(args.session, args.slot, args.value)
if not ok then
    error(update_error, 0)
end
