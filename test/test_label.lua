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
    local status = os.execute(table.concat(quoted, " ") .. " 2>/dev/null")
    return { ok = status == 0, code = status / 256, stderr = "" }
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

-- Rex owns the JSON codec. Match encoded label fields to explicit fixtures.
-- The tests check fields owned by other plugins in the file itself.
local function same_value(left, right)
    if type(left) ~= "table" or type(right) ~= "table" then
        return left == right
    end
    for key, value in pairs(left) do
        if not same_value(value, right[key]) then
            return false
        end
    end
    for key in pairs(right) do
        if left[key] == nil then
            return false
        end
    end
    return true
end

local function copy(value)
    if type(value) ~= "table" then
        return value
    end
    local result = {}
    for key, child in pairs(value) do
        result[key] = copy(child)
    end
    return result
end

local function fixture(id, live)
    local path = directory .. "/" .. id .. ".json"
    local test = { path = path, live = live, calls = {}, documents = {}, decode_only = {} }
    local function record(call)
        test.calls[#test.calls + 1] = call
    end

    rex = {
        args = {},
        session_id = context_id,
        exec = function(argv)
            local result = exec(argv)
            local lock = path .. ".lock"
            if test.release_on_contention and argv[1] == "mkdir" and argv[4] == lock and not result.ok then
                assert(exec({ "rmdir", lock }).ok)
            end
            return result
        end,
        json = {
            decode = function(contents)
                local key = contents:match('^%s*"([%w_]+)"%s*$')
                if key then
                    return key
                end
                local value = test.documents[contents]
                if not value then
                    return nil, "invalid JSON"
                end
                return copy(value)
            end,
            encode = function(value)
                for contents, document in pairs(test.documents) do
                    if not test.decode_only[contents] and same_value(value, document) then
                        return contents
                    end
                end
                return nil, "unexpected JSON document"
            end,
        },
        session = {
            view = function(args)
                equal(args.session_id, id)
                record("view " .. args.session_id)
                if test.read_error then
                    return nil, test.read_error
                end
                return { session_id = id, label = test.live, revision = 1 }
            end,
            set_label = function(args)
                equal(args.session_id, id)
                record("set " .. args.session_id .. " " .. args.label)
                if test.write_error then
                    return nil, test.write_error
                end
                test.live = args.label:match("^%s*(.-)%s*$")
                if test.live == "" then
                    test.live = test.default_label
                end
                return { revision = 1 }
            end,
        },
    }
    return test
end

local function script(args)
    rex.args = args
    return assert(loadfile("label.lua"))()
end

local function run(name, body)
    local start = os.clock()
    body()
    print(("PASS %s (%.3fs CPU)"):format(name, os.clock() - start))
end

run("module and script share the session record", function()
    local test = fixture("session:shared", "work")
    local initial = [[{"purpose":"ship","metadata":{"owner":"opener","notes":[null,{},[],"]}"]}}]]
    local stacked = [[{"base":"work","stack":"🍏","written":"🍏 work","purpose":"ship","metadata":{"owner":"opener","notes":[null,{},[],"]}"]}}]]
    local combined = [[{"base":"work","stack":"🍏","pr":"↗","written":"🍏↗ work","purpose":"ship","metadata":{"owner":"opener","notes":[null,{},[],"]}"]}}]]
    local cleared = [[{"base":"work","pr":"↗","written":"↗ work","purpose":"ship","metadata":{"owner":"opener","notes":[null,{},[],"]}"]}}]]
    test.documents[initial] = { purpose = "ship", metadata = { owner = "opener" } }
    test.documents[stacked] = {
        base = "work", stack = "🍏", written = "🍏 work", purpose = "ship", metadata = { owner = "opener" },
    }
    test.documents[combined] = {
        base = "work", stack = "🍏", pr = "↗", written = "🍏↗ work", purpose = "ship", metadata = { owner = "opener" },
    }
    test.documents[cleared] = {
        base = "work", pr = "↗", written = "↗ work", purpose = "ship", metadata = { owner = "opener" },
    }
    test.documents[ [=[{"base":"work","stack":"🍏","written":"🍏 work"}]=] ] = {
        base = "work", stack = "🍏", written = "🍏 work",
    }
    test.documents[ [=[{"base":"work","stack":"🍏","pr":"↗","written":"🍏↗ work"}]=] ] = {
        base = "work", stack = "🍏", pr = "↗", written = "🍏↗ work",
    }
    test.documents[ [=[{"base":"work","pr":"↗","written":"↗ work"}]=] ] = {
        base = "work", pr = "↗", written = "↗ work",
    }
    test.decode_only[initial] = true
    test.decode_only[stacked] = true
    test.decode_only[combined] = true
    test.decode_only[cleared] = true
    write(test.path, initial)

    local label = require("label")
    assert(label.update("session:shared", "stack", "🍏"))
    equal(read(test.path), stacked)
    script({ session = "session:shared", slot = "pr", value = "↗" })
    equal(read(test.path), combined)
    script({ session = "session:shared", slot = "stack", value = "" })
    equal(read(test.path), cleared)
    assert(label.update("session:shared", "stack", ""))

    equal(test.live, "↗ work")
    equal(table.concat(test.calls, "\n"), [[view session:shared
set session:shared 🍏 work
view session:shared
view session:shared
set session:shared 🍏↗ work
view session:shared
view session:shared
set session:shared ↗ work
view session:shared
view session:shared]])
end)

local rename_cases = {
    { name = "with the previous prefix", live = "🍏↗ my title" },
    { name = "without the previous prefix", live = "my title" },
}

for _, case in ipairs(rename_cases) do
    run("manual rename " .. case.name, function()
        local test = fixture("session:rename", case.live)
        local old = [[{"base":"work","stack":"🍏","pr":"↗","written":"🍏↗ work"}]]
        local renamed = [[{"base":"my title","stack":"🍏","pr":"↗","written":"🍏↗ my title","renamed":true}]]
        local cleared = [[{"base":"my title","written":"my title","renamed":true}]]
        local stack_only = [[{"base":"my title","stack":"🍏","written":"🍏 my title","renamed":true}]]
        test.documents[old] = { base = "work", stack = "🍏", pr = "↗", written = "🍏↗ work" }
        test.documents[renamed] = {
            base = "my title", stack = "🍏", pr = "↗", written = "🍏↗ my title", renamed = true,
        }
        test.documents[stack_only] = { base = "my title", stack = "🍏", written = "🍏 my title", renamed = true }
        test.documents[cleared] = { base = "my title", written = "my title", renamed = true }
        write(test.path, old)

        local label = require("label")
        assert(label.update("session:rename", "base", "automatic title"))
        equal(read(test.path), renamed)
        assert(label.update("session:rename", "pr", ""))
        equal(read(test.path), stack_only)
        assert(label.update("session:rename", "stack", ""))
        assert(label.update("session:rename", "base", "another title"))

        equal(test.live, "my title")
        equal(read(test.path), cleared)
    end)
end

local json_cases = {
    {
        name = "boolean",
        args = [[{"session":"session:boolean","slot":"base","value":"true"}]],
        document = [[{"base":"true","written":"true"}]],
        fields = { session = "session:boolean", slot = "base", value = "true" },
        fields_saved = { base = "true", written = "true" },
        expected_calls = [[view session:boolean
set session:boolean true
view session:boolean]],
    },
    {
        name = "numeric",
        args = [[{"session":"session:numeric","slot":"base","value":"007"}]],
        document = [[{"base":"007","written":"007"}]],
        fields = { session = "session:numeric", slot = "base", value = "007" },
        fields_saved = { base = "007", written = "007" },
        expected_calls = [[view session:numeric
set session:numeric 007
view session:numeric]],
    },
}

for _, case in ipairs(json_cases) do
    run("script accepts " .. case.name .. " text from Rex JSON arguments", function()
        local test = fixture(case.fields.session, "work")
        test.documents[case.args] = case.fields
        test.documents[case.document] = case.fields_saved

        script(assert(rex.json.decode(case.args)))

        equal(test.live, case.fields.value)
        equal(read(test.path), case.document)
        equal(table.concat(test.calls, "\n"), case.expected_calls)
    end)
end

local rex_failure_cases = {
    {
        name = "read",
        field = "read_error",
        calls = "view session:failure",
    },
    {
        name = "write",
        field = "write_error",
        calls = [[view session:failure
set session:failure 🦀 work]],
    },
}

for _, case in ipairs(rex_failure_cases) do
    run("a Rex " .. case.name .. " failure preserves state and releases the lock", function()
        local test = fixture("session:failure", "🍏 work")
        local old = [[{"base":"work","stack":"🍏","written":"🍏 work"}]]
        local proposed = [[{"base":"work","stack":"🦀","written":"🦀 work"}]]
        test.documents[old] = { base = "work", stack = "🍏", written = "🍏 work" }
        test.documents[proposed] = { base = "work", stack = "🦀", written = "🦀 work" }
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

run("a contender retries when the owner releases the lock", function()
    local test = fixture("session:contender", "work")
    local document = [[{"base":"work","pr":"↗","written":"↗ work"}]]
    test.documents[document] = { base = "work", pr = "↗", written = "↗ work" }
    test.release_on_contention = true
    assert(exec({ "mkdir", test.path .. ".lock" }).ok)

    assert(require("label").update("session:contender", "pr", "↗"))

    equal(test.live, "↗ work")
    equal(read(test.path), document)
end)

run("written records the label Rex restored", function()
    local test = fixture("session:default", "custom")
    test.default_label = "quiet-meadow"
    local requested = [[{"base":"","written":""}]]
    local restored = [[{"base":"","written":"quiet-meadow"}]]
    test.documents[requested] = { base = "", written = "" }
    test.documents[restored] = { base = "", written = "quiet-meadow" }

    assert(require("label").update("session:default", "base", ""))

    equal(test.live, "quiet-meadow")
    equal(read(test.path), restored)
end)

print("11 label tests passed")
