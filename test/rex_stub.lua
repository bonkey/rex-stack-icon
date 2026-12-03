-- Host-side stand-ins for Rex's rex.exec and rex.json under Lua 5.1, shared
-- by the Lua test harnesses. JSON decoding goes through Python 3: set
-- STUB_PYTHON to pick the interpreter, which defaults to python3.
local stub = {}

local home = assert(os.getenv("HOME"), "run with an isolated HOME")
local python = os.getenv("STUB_PYTHON") or "python3"
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]+$") or "."

function stub.quote(argument)
    return "'" .. argument:gsub("'", "'\\''") .. "'"
end

function stub.read(path)
    local file = assert(io.open(path, "rb"))
    local contents = assert(file:read("*a"))
    assert(file:close())
    return contents
end

function stub.write(path, contents)
    local file = assert(io.open(path, "wb"))
    assert(file:write(contents))
    assert(file:close())
end

-- rex.exec: run argv without a shell reading it, and capture both streams.
-- `sleep` returns at once so lock retries cost no time.
function stub.exec(argv)
    if argv[1] == "sleep" then
        return { ok = true, code = 0, stdout = "", stderr = "" }
    end
    local quoted = {}
    for index, argument in ipairs(argv) do
        quoted[index] = stub.quote(argument)
    end
    local stdout, stderr = home .. "/.rex-stub-stdout", home .. "/.rex-stub-stderr"
    local command = ("%s >%s 2>%s"):format(table.concat(quoted, " "), stub.quote(stdout), stub.quote(stderr))
    local status, kind, exit_code = os.execute(command)
    local ok, code
    if type(status) == "number" then
        ok, code = status == 0, status / 256
    else
        ok, code = status == true, exit_code or (kind == "exit" and 0 or 1)
    end
    return { ok = ok, code = code, stdout = stub.read(stdout), stderr = stub.read(stderr) }
end

function stub.decode(contents)
    local command = ("%s %s %s"):format(stub.quote(python), stub.quote(here .. "/json_decode.py"), stub.quote(contents))
    local pipe = assert(io.popen(command))
    local source = pipe:read("*a")
    pipe:close()
    if source == "" then
        return nil, "invalid JSON"
    end
    return assert((loadstring or load)(source))()
end

local function is_array(value)
    local count = 0
    for _ in pairs(value) do
        count = count + 1
    end
    return count > 0 and #value == count
end

function stub.encode(value)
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
    if is_array(value) then
        for index, child in ipairs(value) do
            fields[index] = stub.encode(child)
        end
        return "[" .. table.concat(fields, ",") .. "]"
    end
    for key, child in pairs(value) do
        fields[#fields + 1] = stub.encode(key) .. ":" .. stub.encode(child)
    end
    table.sort(fields)
    return "{" .. table.concat(fields, ",") .. "}"
end

return stub
