-- Run daemon.lua in a stub Rex runtime and print what its sessions' labels
-- became. test/test_daemon.py drives it:
--
--   HOME=<isolated> STUB_PYTHON=<python3> lua test/daemon_harness.lua <world.json>
--
-- world.json describes the server and the events to send, shaped as the Rex
-- events reference documents them:
--
--   {"sessions": {"session:one": {"label": "work", "focused": "block:a",
--                                 "pwd": {"block:a": "file://localhost/src"}}},
--    "listed": ["session:one"],
--    "events": [{"name": "terminal.pwd_changed",
--                "ctx": {"session_id": "session:one", "block_id": "block:a"},
--                "ev": {"pwd": "file://localhost/src"}}]}
--
-- Sessions not in `listed` are left out of session.list, as sessions created
-- after the daemon starts are. The output is a JSON object: `labels`, every
-- session's label after startup and after each event, and `logs`.
local root = debug.getinfo(1, "S").source:match("^@(.*)/test/[^/]+$")
package.path = root .. "/test/?.lua;" .. package.path
local stub = require("rex_stub")

local world = assert(stub.decode(stub.read(assert(arg[1], "usage: daemon_harness.lua <world.json>"))))
local sessions = world.sessions
local handlers = {}
local logs = {}

local function session(session_id)
    return assert(sessions[session_id], "unknown session " .. tostring(session_id))
end

local function trim(text)
    return text:match("^%s*(.-)%s*$")
end

local methods = {}

methods["session.list"] = function()
    local listed = {}
    for index, session_id in ipairs(world.listed or {}) do
        listed[index] = { session_id = session_id, label = session(session_id).label }
    end
    return { sessions = listed }
end

methods["target.resolve"] = function(args)
    assert(args.kinds[1] == "block" and #args.kinds == 1, "resolve a block")
    assert(args.queries[1] == "" and #args.queries == 1, "ask for the default block")
    local target = sessions[args.scope.session]
    if not target or not target.focused then
        return { results = { { status = "not_found" } } }
    end
    return { results = { { status = "found", target = { kind = "block", id = target.focused } } } }
end

methods["com.superlogical.terminal.pwd"] = function(args)
    local pwd = session(args.session_id).pwd
    return { pwd = pwd and pwd[assert(args.block_id, "block_id is required")] }
end

-- A world may override individual commands, so a case can fail one (`hostname`)
-- while every other command still runs. Worlds without "exec" behave as before.
local function exec(argv)
    local override = world.exec and world.exec[argv[1]]
    if override then
        return override
    end
    return stub.exec(argv)
end

rex = {
    args = {},
    exec = exec,
    json = { decode = stub.decode, encode = stub.encode },
    log = function(level, message)
        logs[#logs + 1] = level .. " " .. message
        io.stderr:write(level, " ", message, "\n")
    end,
    on = function(name, handler)
        handlers[name] = handler
    end,
    call = function(method, args)
        local handler = assert(methods[method], "unexpected method " .. method)
        return handler(args or {})
    end,
    session = {
        view = function(args)
            local target = session(assert(args.session_id, "session_id is required"))
            target.revision = target.revision or 1
            return { session_id = args.session_id, label = target.label, revision = target.revision }
        end,
        set_label = function(args)
            local target = session(assert(args.session_id, "session_id is required"))
            target.label = trim(args.label)
            target.revision = (target.revision or 1) + 1
            return { revision = target.revision }
        end,
    },
}

local snapshots = {}
local function snapshot()
    local labels = {}
    for session_id, target in pairs(sessions) do
        labels[session_id] = target.label
    end
    snapshots[#snapshots + 1] = labels
end

assert(loadfile(root .. "/daemon.lua"))()
snapshot()
for _, event in ipairs(world.events or {}) do
    local handler = assert(handlers[event.name], "daemon.lua has no handler for " .. event.name)
    handler(event.ctx or {}, event.ev or {})
    snapshot()
end

io.write(stub.encode({ labels = snapshots, logs = logs }), "\n")
