local home = assert(os.getenv("HOME"), "run with an isolated HOME")
local directory = home .. "/.local/state/rex/labels"

package.path = "test/?.lua;" .. package.path
local stub = require("rex_stub")
local exec, read, write = stub.exec, stub.read, stub.write
local decode, encode = stub.decode, stub.encode

assert(exec({ "mkdir", "-p", directory }).ok)

local function equal(actual, expected)
    assert(actual == expected, ("expected %s, got %s"):format(tostring(expected), tostring(actual)))
end

local function saved(test)
    return assert(decode(read(test.path)))
end

local function present(path)
    return exec({ "test", "-e", path }).ok
end

-- Leaves the session lock as another writer would: its directory and owner.
local function hold_lock(test, owner)
    assert(exec({ "mkdir", test.lock }).ok)
    if owner then
        write(test.lock .. "/owner", owner)
    end
end

local function fixture(id, live)
    local path = directory .. "/" .. id .. ".json"
    local test = { path = path, lock = path .. ".lock", live = live, calls = {}, set_count = 0, view_count = 0 }
    function test.record(action, detail)
        test.calls[#test.calls + 1] = action .. " " .. detail
    end

    rex = {
        args = {},
        exec = function(argv)
            local result = exec(argv)
            if test.release_on_contention and argv[1] == "mkdir" and argv[2] == test.lock and not result.ok then
                assert(exec({ "rmdir", test.lock }).ok)
            end
            return result
        end,
        json = { decode = decode, encode = encode },
        session = {
            view = function(args)
                equal(args.session_id, id)
                test.record("view", id)
                test.view_count = test.view_count + 1
                if test.read_error or test.fail_view == test.view_count then
                    return nil, test.read_error or "Rex disconnected"
                end
                return { session_id = id, label = test.live }
            end,
            set_label = function(args)
                equal(args.session_id, id)
                test.record("set", id .. " " .. args.label)
                test.set_count = test.set_count + 1
                if test.write_error then
                    return nil, test.write_error
                end
                local effective = args.label:match("^%s*(.-)%s*$")
                test.live = effective ~= "" and effective or test.default_label
                return {}
            end,
        },
    }
    return test
end

-- Runs label.lua the way `rex do label.lua` does: arguments in rex.args.
local function script(args)
    rex.args = args
    local chunk = assert(loadfile("label.lua"))
    local ran, result = pcall(chunk)
    rex.args = {}
    return ran, result
end

local test_count = 0
local function run(name, body)
    local start = os.clock()
    body()
    test_count = test_count + 1
    print(("PASS %s (%.3fs CPU)"):format(name, os.clock() - start))
    io.stdout:flush()
end

run("script and module share the session record and keep foreign members", function()
    local test = fixture("session:shared", "work")
    write(test.path, [[{"purpose":"ship","metadata":{"owner":"opener","notes":["]}"]}}]])

    local ran, result = script({ session = "session:shared", slot = "stack", value = "🍏" })
    equal(ran, true)
    equal(result.label, "🍏 work")
    equal(result.changed, true)
    local stacked = saved(test)
    equal(stacked.base, "work")
    equal(stacked.stack, "🍏")
    equal(stacked.written, "🍏 work")

    local label = require("label")
    assert(label.update("session:shared", "pr", "↗"))
    local combined = saved(test)
    equal(combined.stack, "🍏")
    equal(combined.pr, "↗")
    equal(combined.written, "🍏↗ work")

    assert(script({ session = "session:shared", slot = "stack", value = "" }))
    local unchanged = assert(label.update("session:shared", "stack", ""))
    equal(unchanged.changed, false)
    local cleared = saved(test)
    equal(cleared.stack, nil)
    equal(cleared.pr, "↗")
    equal(cleared.written, "↗ work")
    equal(cleared.purpose, "ship")
    equal(cleared.metadata.owner, "opener")
    equal(cleared.metadata.notes[1], "]}")
    equal(test.live, "↗ work")
    equal(test.set_count, 3)
end)

run("script reports a failure as an error", function()
    fixture("session:script-error", "work")

    local ran, err = script({ session = "session:script-error", slot = "title", value = "x" })

    equal(ran, false)
    equal(err, "label: unknown slot title")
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

run("a manual rename without a separator keeps the glyphs in the base", function()
    local test = fixture("session:tight", "🍏↗title")
    write(test.path, [[{"base":"work","stack":"🍏","pr":"↗","written":"🍏↗ work"}]])

    assert(require("label").update("session:tight", "base", "automatic title"))

    local state = saved(test)
    equal(state.base, "🍏↗title")
    equal(state.written, "🍏↗ 🍏↗title")
    equal(state.renamed, true)
    equal(test.live, "🍏↗ 🍏↗title")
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

        assert(script(assert(rex.json.decode(case.args))))

        equal(test.live, case.expected)
        local state = saved(test)
        equal(state.base, case.expected)
        equal(state.written, case.expected)
        equal(test.set_count, 1)
    end)
end

run("an unchanged label makes no setter call", function()
    local test = fixture("session:unchanged", "007")
    local label = require("label")

    local result = assert(label.update("session:unchanged", "base", "007"))

    equal(result.changed, false)
    equal(test.set_count, 0)
    equal(saved(test).written, "007")
    assert(label.update("session:unchanged", "stack", "🍏"))
    equal(test.live, "🍏 007")
end)

run("written records the label Rex shows after the set", function()
    local test = fixture("session:trimmed", "work")
    local label = require("label")

    local result = assert(label.update("session:trimmed", "base", " expanded "))
    equal(result.label, "expanded")
    equal(saved(test).written, "expanded")
    assert(label.update("session:trimmed", "base", "next"))

    local state = saved(test)
    equal(test.live, "next")
    equal(state.base, "next")
    equal(state.renamed, nil)
end)

run("written records the label Rex restored", function()
    local test = fixture("session:default", "custom")
    test.default_label = "quiet-meadow"

    assert(require("label").update("session:default", "base", ""))

    local state = saved(test)
    equal(test.live, "quiet-meadow")
    equal(test.set_count, 1)
    equal(state.base, "")
    equal(state.written, "quiet-meadow")
end)

run("a lost follow-up read records the requested label", function()
    local test = fixture("session:lost-read", "expanded")
    write(test.path, [[{"base":"expanded","written":"expanded"}]])
    test.fail_view = 2

    assert(require("label").update("session:lost-read", "stack", "🍏"))

    local state = saved(test)
    equal(test.live, "🍏 expanded")
    equal(state.written, "🍏 expanded")
    equal(state.stack, "🍏")
end)

local rex_failure_cases = {
    { name = "read", field = "read_error", calls = "view session:failure",
        error = "label: no session session:failure" },
    { name = "write", field = "write_error", calls = [[view session:failure
set session:failure 🦀 work]], error = "label: set_label session:failure: Rex refused the request" },
}

for _, case in ipairs(rex_failure_cases) do
    run("a Rex " .. case.name .. " failure preserves the record and releases the lock", function()
        local test = fixture("session:failure", "🍏 work")
        local old = [[{"base":"work","stack":"🍏","written":"🍏 work"}]]
        test[case.field] = "Rex refused the request"
        write(test.path, old)

        local ok, err = require("label").update("session:failure", "stack", "🦀")

        equal(ok, nil)
        equal(err, case.error)
        equal(read(test.path), old)
        equal(test.live, "🍏 work")
        equal(table.concat(test.calls, "\n"), case.calls)
        equal(present(test.lock), false)
    end)
end

run("a failed save preserves the record and releases the lock", function()
    local test = fixture("session:save-failure", "work")
    local old = [[{"base":"work","written":"work","purpose":"ship"}]]
    write(test.path, old)
    local rename = os.rename
    os.rename = function(from, to)
        if to == test.path then
            return nil, "could not replace record"
        end
        return rename(from, to)
    end

    local ok, err = require("label").update("session:save-failure", "stack", "🍏")
    os.rename = rename

    equal(ok, nil)
    equal(err, "label: could not replace record")
    equal(read(test.path), old)
    equal(present(test.lock), false)
    equal(exec({ "find", directory, "-name", "*.tmp" }).stdout, "")
end)

run("a lock with a live owner bounds contention and leaves the owner alone", function()
    local test = fixture("session:busy", "work")
    hold_lock(test, "9999999999 other-writer")

    local ok, err = require("label").update("session:busy", "pr", "↗")

    equal(ok, nil)
    equal(err, "label: session:busy is locked by another writer")
    equal(#test.calls, 0)
    equal(read(test.lock .. "/owner"), "9999999999 other-writer")
end)

local stale_lock_cases = {
    { name = "an owner older than 30 seconds", owner = "1 dead-writer" },
    { name = "no owner at the end of the wait", owner = nil },
}

for _, case in ipairs(stale_lock_cases) do
    run("a lock with " .. case.name .. " is broken", function()
        local test = fixture("session:stale", "work")
        hold_lock(test, case.owner)

        assert(require("label").update("session:stale", "pr", "↗"))

        equal(test.live, "↗ work")
        equal(saved(test).written, "↗ work")
        equal(present(test.lock), false)
    end)
end

run("a contender retries when the owner releases the lock", function()
    local test = fixture("session:contender", "work")
    test.release_on_contention = true
    hold_lock(test, nil)

    assert(require("label").update("session:contender", "pr", "↗"))

    equal(test.live, "↗ work")
    local state = saved(test)
    equal(state.base, "work")
    equal(state.pr, "↗")
    equal(state.written, "↗ work")
    equal(present(test.lock), false)
end)

run("an unreadable record is an error before Rex is asked", function()
    local test = fixture("session:invalid", "work")
    local raw = [[{"invalid":]]
    write(test.path, raw)

    local ok, err = require("label").update("session:invalid", "stack", "🍏")

    equal(ok, nil)
    equal(err, "label: unreadable " .. test.path)
    equal(read(test.path), raw)
    equal(#test.calls, 0)
    equal(present(test.lock), false)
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

run("a purpose written by another writer survives a later update", function()
    local test = fixture("session:purpose", "work")
    write(test.path, [[{"base":"work","written":"work","purpose":{"title":"ship","links":["MPP-1"]}}]])

    assert(require("label").update("session:purpose", "stack", "🍏"))

    equal(read(test.path),
        [[{"base":"work","purpose":{"links":["MPP-1"],"title":"ship"},"stack":"🍏","written":"🍏 work"}]])
end)

local session_id_cases = {
    { name = "empty", id = "" },
    { name = "path-like", id = "../escape" },
    { name = "hidden", id = ".hidden" },
}

for _, case in ipairs(session_id_cases) do
    run("a session id that is " .. case.name .. " is refused", function()
        local test = fixture("session:unused", "work")

        local ok, err = require("label").update(case.id, "stack", "🍏")

        equal(ok, nil)
        equal(err, "label: no usable session id")
        equal(#test.calls, 0)
    end)
end

print(test_count .. " label tests passed")
