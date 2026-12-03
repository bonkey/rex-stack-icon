local home = assert(os.getenv("HOME"), "run with an isolated HOME")
local directory = home .. "/.local/state/rex/labels"
local context_id = "session:other"

local function quote(argument)
    return "'" .. argument:gsub("'", "'\\''") .. "'"
end

local function exec(argv)
    if argv[1] == "sleep" then
        return { ok = true, code = 0, stderr = "" }
    end
    local quoted = {}
    for index, argument in ipairs(argv) do
        quoted[index] = quote(argument)
    end
    local status, kind, code = os.execute(table.concat(quoted, " ") .. " 2>/dev/null")
    if type(status) == "number" then
        return { ok = status == 0, code = status / 256, stderr = "" }
    end
    return { ok = status == true, code = code or (kind == "exit" and 0 or 1), stderr = "" }
end

assert(exec({ "mkdir", "-p", directory }).ok)

local function equal(actual, expected)
    assert(actual == expected, ("expected %s, got %s"):format(tostring(expected), tostring(actual)))
end

local function read(path)
    local file = assert(io.open(path, "rb"))
    local contents = assert(file:read("*a"))
    assert(file:close())
    return contents
end

local function write(path, contents)
    local file = assert(io.open(path, "wb"))
    assert(file:write(contents))
    assert(file:close())
end

local function decode(contents)
    local pipe = assert(io.popen("python3 test/json_decode.py " .. quote(contents)))
    local source = pipe:read("*a")
    pipe:close()
    if source == "" then
        return nil, "invalid JSON"
    end
    return assert((loadstring or load)(source))()
end

local function encode(value)
    if type(value) == "string" then
        local escaped = value:gsub('[%z\1-\31\\"]', function(byte)
            return ('\\u%04x'):format(byte:byte())
        end)
        return '"' .. escaped .. '"'
    end
    if type(value) ~= "table" then
        return tostring(value)
    end
    local fields = {}
    for key, child in pairs(value) do
        fields[#fields + 1] = encode(key) .. ":" .. encode(child)
    end
    table.sort(fields)
    return "{" .. table.concat(fields, ",") .. "}"
end

local function saved(test)
    return assert(decode(read(test.path)))
end

local function fixture(id, live)
    local path = directory .. "/" .. id .. ".json"
    local test = {
        path = path, live = live, calls = {}, attached = { [id] = true },
        revision = 1, set_count = 0, view_count = 0,
    }
    function test.record(action, session)
        test.calls[#test.calls + 1] = action .. " " .. session
    end
    function test.change_label(value)
        if test.live ~= value then
            test.live = value
            test.revision = test.revision + 1
        end
    end
    local function view(session)
        return { session_id = session, label = test.live, revision = test.revision }
    end
    local function unattached(session)
        return "stream is not attached to session " .. session .. " (status=409 code=conflict)"
    end

    rex = {
        args = {},
        session_id = id,
        exec = function(argv)
            local result = exec(argv)
            local lock = path .. ".lock"
            if test.release_on_contention and argv[1] == "mkdir" and argv[4] == lock and not result.ok then
                assert(exec({ "rmdir", lock }).ok)
            end
            return result
        end,
        json = { decode = decode, encode = encode },
        session = {
            attach = function(args)
                equal(args.session_id, id)
                test.record("attach", id)
                test.attached[id] = true
                return { view = view(id) }
            end,
            detach = function(args)
                equal(args.session_id, id)
                test.record("detach", id)
                test.attached[id] = nil
                return {}
            end,
            view = function(args)
                local session = args.session_id
                test.record("view", session)
                if not test.attached[session] then
                    return nil, unattached(session)
                end
                if session == context_id then
                    return { session_id = session, label = "other", revision = 1 }
                end
                equal(session, id)
                test.view_count = test.view_count + 1
                if test.read_error or test.fail_view == test.view_count then
                    return nil, test.read_error or "Rex disconnected"
                end
                return view(id)
            end,
            set_label = function(args)
                equal(args.session_id, id)
                test.record("set", id .. " " .. args.label)
                test.set_count = test.set_count + 1
                if not test.attached[id] then
                    return nil, unattached(id)
                end
                if test.write_error then
                    return nil, test.write_error
                end
                local effective = args.label:match("^%s*(.-)%s*$")
                test.change_label(effective ~= "" and effective or test.default_label)
                local result = { revision = test.revision }
                if test.after_set then
                    test.after_set()
                end
                return result
            end,
        },
    }
    return test
end

local function script(args)
    rex.args = args
    return assert(loadfile("label.lua"))()
end

local test_count = 0
local function run(name, body)
    local start = os.clock()
    body()
    test_count = test_count + 1
    print(("PASS %s (%.3fs CPU)"):format(name, os.clock() - start))
    io.stdout:flush()
end

run("unscoped script and cross-session module share the session record", function()
    local test = fixture("session:shared", "work")
    write(test.path, [[{"purpose":"ship","metadata":{"owner":"opener","notes":[null,{},[],"]}"]}}]])
    rex.session_id = nil
    test.attached = {}

    script({ session = "session:shared", slot = "stack", value = "🍏" })
    equal(test.attached["session:shared"], nil)
    local stacked = saved(test)
    equal(stacked.base, "work")
    equal(stacked.stack, "🍏")
    equal(stacked.written, "🍏 work")

    rex.session_id = context_id
    test.attached[context_id] = true
    local label = require("label")
    assert(label.update("session:shared", "pr", "↗"))
    equal(rex.session_id, context_id)
    equal(assert(rex.session.view({ session_id = context_id })).label, "other")
    equal(test.attached["session:shared"], nil)
    local combined = saved(test)
    equal(combined.stack, "🍏")
    equal(combined.pr, "↗")
    equal(combined.written, "🍏↗ work")

    script({ session = "session:shared", slot = "stack", value = "" })
    assert(label.update("session:shared", "stack", ""))
    local cleared = saved(test)
    equal(cleared.stack, nil)
    equal(cleared.pr, "↗")
    equal(cleared.written, "↗ work")
    equal(cleared.purpose, "ship")
    equal(cleared.metadata.owner, "opener")
    assert(read(test.path):find([["metadata":{"owner":"opener","notes":[null,{},[],"]}"]}]], 1, true))
    equal(test.live, "↗ work")
    equal(test.set_count, 3)
end)

run("a pre-existing target attachment is preserved", function()
    local test = fixture("session:attached", "work")
    rex.session_id = context_id

    assert(require("label").update("session:attached", "stack", "🍏"))

    equal(test.attached["session:attached"], true)
    equal(test.live, "🍏 work")
end)

local rename_cases = {
    { name = "with the previous prefix", live = "🍏↗ my title" },
    { name = "without the previous prefix", live = "my title" },
}

for _, case in ipairs(rename_cases) do
    run("manual rename " .. case.name, function()
        local test = fixture("session:rename", case.live)
        write(test.path, [[{"base":"work","stack":"🍏","pr":"↗","written":"🍏↗ work"}]])

        local label = require("label")
        assert(label.update("session:rename", "base", "automatic title"))
        equal(saved(test).written, "🍏↗ my title")
        assert(label.update("session:rename", "pr", ""))
        equal(saved(test).written, "🍏 my title")
        assert(label.update("session:rename", "stack", ""))
        assert(label.update("session:rename", "base", "another title"))

        local state = saved(test)
        equal(test.live, "my title")
        equal(state.base, "my title")
        equal(state.written, "my title")
        equal(state.renamed, true)
        equal(state.stack, nil)
        equal(state.pr, nil)
    end)
end

run("a manual rename without a separator recovers the base title", function()
    local test = fixture("session:tight", "🍏↗title")
    write(test.path, [[{"base":"work","stack":"🍏","pr":"↗","written":"🍏↗ work"}]])

    assert(require("label").update("session:tight", "base", "automatic title"))

    local state = saved(test)
    equal(state.base, "title")
    equal(state.written, "🍏↗ title")
    equal(state.renamed, true)
    equal(test.live, "🍏↗ title")
    equal(test.set_count, 1)
end)

run("a manual rename to the icons alone gives an empty base", function()
    local test = fixture("session:icons", "🍏↗")
    write(test.path, [[{"base":"work","stack":"🍏","pr":"↗","written":"🍏↗ work"}]])

    assert(require("label").update("session:icons", "base", "automatic title"))

    local state = saved(test)
    equal(state.base, "")
    equal(state.written, "🍏↗")
    equal(state.renamed, true)
    equal(test.live, "🍏↗")
    equal(test.set_count, 0)
end)

local json_cases = {
    { name = "boolean", args = [[{"session":"session:boolean","slot":"base","value":"true"}]],
        session = "session:boolean", expected = "true" },
    { name = "numeric", args = [[{"session":"session:numeric","slot":"base","value":"007"}]],
        session = "session:numeric", expected = "007" },
}

for _, case in ipairs(json_cases) do
    run("script accepts " .. case.name .. " text from Rex JSON arguments", function()
        local test = fixture(case.session, "work")

        script(assert(rex.json.decode(case.args)))

        equal(test.live, case.expected)
        local state = saved(test)
        equal(state.base, case.expected)
        equal(state.written, case.expected)
        equal(test.set_count, 1)
    end)
end

run("a normalized no-op makes no setter call", function()
    local test = fixture("session:normalized", "007")
    local label = require("label")

    assert(label.update("session:normalized", "base", " 　007  "))

    equal(test.set_count, 0)
    equal(saved(test).written, "007")
    assert(label.update("session:normalized", "stack", "🍏"))
    equal(test.live, "🍏 007")
end)

local concurrent_cases = {
    { name = "window change", session = "session:window", next_label = "next", base = "next" },
    { name = "manual rename", session = "session:manual", manual_label = "my title",
        next_label = "my title", base = "my title", renamed = true },
}

for _, case in ipairs(concurrent_cases) do
    run("a concurrent " .. case.name .. " preserves rename detection", function()
        local test = fixture(case.session, "work")
        test.after_set = function()
            if case.manual_label then
                test.change_label(case.manual_label)
            else
                test.revision = test.revision + 1
            end
        end

        local label = require("label")
        assert(label.update(case.session, "base", " expanded "))
        equal(saved(test).written, "expanded")
        test.after_set = nil
        assert(label.update(case.session, "base", "next"))

        local state = saved(test)
        equal(test.live, case.next_label)
        equal(state.base, case.base)
        equal(state.renamed, case.renamed)
    end)
end

local rex_failure_cases = {
    { name = "read", field = "read_error", calls = "view session:failure" },
    { name = "write", field = "write_error", calls = [[view session:failure
set session:failure 🦀 work]] },
}

for _, case in ipairs(rex_failure_cases) do
    run("a Rex " .. case.name .. " failure preserves state and releases the lock", function()
        local test = fixture("session:failure", "🍏 work")
        local old = [[{"base":"work","stack":"🍏","written":"🍏 work"}]]
        test[case.field] = "Rex refused the request"
        write(test.path, old)

        local ok, err = require("label").update("session:failure", "stack", "🦀")

        equal(ok, nil)
        assert(err:find("Rex refused the request", 1, true), err)
        equal(read(test.path), old)
        equal(test.live, "🍏 work")
        equal(table.concat(test.calls, "\n"), case.calls)
        equal(exec({ "test", "-e", test.path .. ".lock" }).ok, false)
    end)
end

local retry_cases = {
    { name = "follow-up read failure", fail_view = 2, error = "Rex disconnected" },
    { name = "final rename failure", fail_rename = true, error = "could not replace record" },
}

for _, case in ipairs(retry_cases) do
    run("retry after " .. case.name .. " recognizes the applied write", function()
        local test = fixture("session:retry", "expanded")
        local old = [[{"base":"expanded","written":"expanded"}]]
        write(test.path, old)
        test.fail_view = case.fail_view
        local rename = os.rename
        os.rename = function(from, to)
            if case.fail_rename and to == test.path then
                return nil, "could not replace record"
            end
            return rename(from, to)
        end

        local label = require("label")
        local ok, err = label.update("session:retry", "stack", "🍏")
        os.rename = rename
        equal(ok, nil)
        assert(err:find(case.error, 1, true), err)
        equal(read(test.path), old)
        equal(test.live, "🍏 expanded")
        equal(exec({ "test", "-e", test.path .. ".lock" }).ok, false)
        write(test.path, [[{"base":"expanded","written":"expanded","purpose":"ship"}]])
        assert(label.update("session:retry", "stack", "🍏"))

        local state = saved(test)
        equal(test.live, "🍏 expanded")
        equal(test.set_count, 1)
        equal(state.base, "expanded")
        equal(state.stack, "🍏")
        equal(state.written, "🍏 expanded")
        equal(state.renamed, nil)
        equal(state.purpose, "ship")
    end)
end

run("a busy lock bounds contention and leaves the owner alone", function()
    local test = fixture("session:busy", "work")
    local lock = test.path .. ".lock"
    assert(exec({ "mkdir", lock }).ok)

    local ok, err = require("label").update("session:busy", "pr", "↗")

    equal(ok, nil)
    assert(err:find("session label is locked", 1, true), err)
    equal(#test.calls, 0)
    equal(exec({ "test", "-d", lock }).ok, true)
end)

run("a persistence error is returned before changing the live label", function()
    local test = fixture("session:invalid", "work")
    local raw = [[{"invalid":]]
    write(test.path, raw)

    local ok, err = require("label").update("session:invalid", "stack", "🍏")

    equal(ok, nil)
    assert(err:find("invalid JSON", 1, true), err)
    equal(read(test.path), raw)
    equal(#test.calls, 0)
    equal(exec({ "test", "-e", test.path .. ".lock" }).ok, false)
end)

local invalid_field_cases = {
    { name = "numeric base", raw = [[{"base":7,"written":"🍏 work"}]] },
    { name = "object stack", raw = [[{"base":"work","stack":{},"written":"🍏 work"}]] },
    { name = "array pr", raw = [[{"base":"work","pr":[],"written":"🍏 work"}]] },
    { name = "boolean written", raw = [[{"base":"work","written":true}]] },
}

for _, case in ipairs(invalid_field_cases) do
    run("a non-string " .. case.name .. " field is a persistence error", function()
        local test = fixture("session:field", "🍏 work")
        write(test.path, case.raw)

        local ok, err = require("label").update("session:field", "stack", "🦀")

        equal(ok, nil)
        assert(err:find(test.path, 1, true), err)
        assert(not err:find("attempt to", 1, true), err)
        equal(read(test.path), case.raw)
        equal(#test.calls, 0)
        equal(exec({ "test", "-e", test.path .. ".lock" }).ok, false)
    end)
end

run("a non-string pending state field is a persistence error naming its file", function()
    local test = fixture("session:pending-field", "🍏 work")
    local raw = [[{"base":"work","stack":"🍏","written":"🍏 work"}]]
    local pending_raw = [[{"state":{"base":7},"revision":2}]]
    write(test.path, raw)
    write(test.path .. ".pending", pending_raw)

    local ok, err = require("label").update("session:pending-field", "stack", "🦀")

    equal(ok, nil)
    assert(err:find(test.path .. ".pending", 1, true), err)
    assert(not err:find("attempt to", 1, true), err)
    equal(read(test.path), raw)
    equal(read(test.path .. ".pending"), pending_raw)
    equal(#test.calls, 0)
    equal(exec({ "test", "-e", test.path .. ".lock" }).ok, false)
end)

run("null state fields are accepted like absent fields", function()
    local test = fixture("session:nulls", "work")
    write(test.path, [[{"base":null,"stack":null,"pr":null,"written":null}]])

    assert(require("label").update("session:nulls", "stack", "🍏"))

    local state = saved(test)
    equal(state.base, "work")
    equal(state.stack, "🍏")
    equal(state.written, "🍏 work")
    equal(test.live, "🍏 work")
end)

run("a contender retries when the owner releases the lock", function()
    local test = fixture("session:contender", "work")
    test.release_on_contention = true
    assert(exec({ "mkdir", test.path .. ".lock" }).ok)

    assert(require("label").update("session:contender", "pr", "↗"))

    equal(test.live, "↗ work")
    local state = saved(test)
    equal(state.base, "work")
    equal(state.pr, "↗")
    equal(state.written, "↗ work")
end)

run("written records the label Rex restored", function()
    local test = fixture("session:default", "custom")
    test.default_label = "quiet-meadow"

    assert(require("label").update("session:default", "base", ""))
    assert(require("label").update("session:default", "base", " "))

    local state = saved(test)
    equal(test.live, "quiet-meadow")
    equal(test.set_count, 1)
    equal(state.base, "")
    equal(state.written, "quiet-meadow")
end)

run("published purpose survives a later label update", function()
    local test = fixture("session:publish-first", "work")
    local purpose = [[{"title":"ship","links":[null]}]]
    local published = [[{"purpose":{"title":"ship","links":[null]}}]]
    local stacked = [[{"base":"work","stack":"🍏","written":"🍏 work","purpose":{"title":"ship","links":[null]}}]]

    local label = require("label")
    assert(label.publish_purpose("session:publish-first", purpose))
    equal(read(test.path), published)
    assert(label.update("session:publish-first", "stack", "🍏"))

    equal(read(test.path), stacked)
    equal(exec({ "test", "-e", test.path .. ".lock" }).ok, false)
end)

run("publishing a purpose keeps the label slots", function()
    local test = fixture("session:update-first", "work")
    local initial = [[{"purpose":"draft","metadata":[null,{}]}]]
    local stacked = [[{"base":"work","stack":"🍏","written":"🍏 work","purpose":"draft","metadata":[null,{}]}]]
    local published = [[{"base":"work","stack":"🍏","written":"🍏 work","metadata":[null,{}],"purpose":"ship"}]]
    write(test.path, initial)

    local label = require("label")
    assert(label.update("session:update-first", "stack", "🍏"))
    assert(label.publish_purpose("session:update-first", [["ship"]]))

    equal(read(test.path), published)
    equal(test.live, "🍏 work")
    equal(table.concat(test.calls, "\n"), [[view session:update-first
set session:update-first 🍏 work
view session:update-first]])
    equal(exec({ "test", "-e", test.path .. ".lock" }).ok, false)
end)

run("a busy lock stops purpose publication and leaves the record alone", function()
    local test = fixture("session:publish-busy", "work")
    local old = [[{"base":"work","written":"work","purpose":"draft"}]]
    local lock = test.path .. ".lock"
    write(test.path, old)
    assert(exec({ "mkdir", lock }).ok)

    local ok, err = require("label").publish_purpose("session:publish-busy", [["ship"]])

    equal(ok, nil)
    assert(err:find("session label is locked", 1, true), err)
    equal(read(test.path), old)
    equal(exec({ "test", "-d", lock }).ok, true)
end)

local publish_failure_cases = {
    { name = "an invalid record", record = [[{"invalid":]], purpose = [["ship"]], message = "invalid JSON" },
    -- fails at the JSON decode check, before the lock is taken
    { name = "invalid purpose JSON", record = [[{"purpose":"draft"}]], purpose = [[ship]], message = "invalid JSON" },
}

for _, case in ipairs(publish_failure_cases) do
    run("purpose publication with " .. case.name .. " preserves the record and releases the lock", function()
        local test = fixture("session:publish-failure", "work")
        write(test.path, case.record)

        local ok, err = require("label").publish_purpose("session:publish-failure", case.purpose)

        equal(ok, nil)
        assert(err:find(case.message, 1, true), err)
        equal(read(test.path), case.record)
        equal(exec({ "test", "-e", test.path .. ".lock" }).ok, false)
    end)
end

run("a failed rename inside the lock preserves the record and releases the lock", function()
    local test = fixture("session:publish-locked-failure", "work")
    local old = [[{"purpose":"draft"}]]
    write(test.path, old)
    local rename = os.rename
    os.rename = function(from, to)
        if to == test.path then
            return nil, "could not replace record"
        end
        return rename(from, to)
    end

    local ok, err
    local completed = pcall(function()
        ok, err = require("label").publish_purpose("session:publish-locked-failure", [["ship"]])
    end)
    os.rename = rename

    equal(completed, true)
    equal(ok, nil)
    assert(err:find("could not replace record", 1, true), err)
    equal(read(test.path), old)
    equal(exec({ "test", "-e", test.path .. ".lock" }).ok, false)
end)

print(test_count .. " label tests passed")
