-- rex-stack-icon daemon: keep each Rex session's `stack` label slot showing
-- the technology of the folder its focused terminal is in.
--
--   rex do /absolute/path/to/rex-stack-icon/daemon.lua --all
--
-- At startup and when a session is created, the focused terminal of the
-- session's active window is asked for its folder. When a terminal reports a
-- new folder, the report counts only if that terminal is the session's focused
-- one: a background terminal does not replace the session's icon. A terminal
-- that has not reported a folder yet is picked up by its next report.
--
-- Options come from ~/.config/rex/rex-stack-icon/config.lua; see init.lua.

local terminal_pwd_method = "com.superlogical.terminal.pwd"

local function plugin_dir()
    local source = debug.getinfo(1, "S").source
    return source:match("^@(.+)/[^/]+$") or "."
end

local directory = plugin_dir()
package.path = directory .. "/?.lua;" .. package.path
local label = require("label")
local detector = directory .. "/stack-icon.py"

local function warn(message)
    rex.log("warn", "rex-stack-icon: " .. message)
end

local function read_config()
    local home = os.getenv("HOME") or ""
    local path = home .. "/.config/rex/rex-stack-icon/config.lua"
    local file = io.open(path, "r")
    if not file then
        return {}
    end
    file:close()
    local chunk, load_error = loadfile(path)
    if not chunk then
        warn("cannot read config: " .. tostring(load_error))
        return {}
    end
    local loaded, config = pcall(chunk)
    if not loaded then
        warn("cannot read config: " .. tostring(config))
        return {}
    end
    return config
end

local options = require("init").setup(read_config())

-- The names this machine goes by in a file:// URL's host part.
local function local_hosts()
    local hosts = { [""] = true, localhost = true }
    local result = rex.exec({ "hostname" })
    local name = ""
    if result and result.ok and type(result.stdout) == "string" then
        name = result.stdout:gsub("%s+$", ""):lower()
    end
    if name ~= "" then
        hosts[name] = true
        hosts[name:match("^[^.]*")] = true
    else
        local detail = "empty output"
        if result and type(result.stderr) == "string" then
            local trimmed = result.stderr:match("^%s*(.-)%s*$")
            if trimmed ~= "" then
                detail = trimmed
            end
        end
        warn("cannot resolve the machine hostname: " .. detail)
    end
    return hosts
end

local hosts = local_hosts()

-- The local folder a terminal's `file://host/path` report names, or nil for a
-- missing, malformed or nonlocal report. Percent escapes are decoded once and
-- a literal `+` stays a plus sign.
local function local_folder(url)
    if type(url) ~= "string" then
        return nil
    end
    local host, encoded = url:match("^file://([^/]*)(/.*)$")
    if not host or not hosts[host:lower()] then
        return nil
    end
    if encoded:find("%%[^%x]") or encoded:find("%%%x[^%x]") or encoded:find("%%%x?$") then
        return nil
    end
    local path = encoded:gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end)
    if path:find("%z") then
        return nil
    end
    local result = rex.exec({ "test", "-d", path })
    if not (result and result.ok) then
        return nil
    end
    return path
end

-- The focused block of the session's active window, or nil.
local function focused_block(session_id)
    local result, resolve_error = rex.call("target.resolve", {
        kinds = { "block" },
        queries = { "" },
        scope = { session = session_id },
    })
    if not result then
        warn("cannot find the focused block of " .. session_id .. ": " .. tostring(resolve_error))
        return nil
    end
    local entry = result.results and result.results[1]
    if not entry or entry.status == "not_found" or entry.status == "ambiguous" then
        return nil
    end
    local target = entry.target or entry
    return target.block_id or target.id
end

-- Detect the folder's icon and write it to the session's stack slot. A
-- detector that fails to run leaves the label as it was.
local function show_icon(session_id, url)
    local folder = local_folder(url)
    if not folder then
        return
    end
    local result, exec_error = rex.exec({ "python3", detector, "--detect", folder, "--icons", options.icons })
    if not (result and result.ok) then
        warn("detector failed for " .. folder .. ": " .. tostring(result and result.stderr or exec_error))
        return
    end
    -- A successful run can still report a diagnostic, such as an unknown icon
    -- set or an unparsable overrides.toml line; pass it on to the log.
    local diagnostic = (result.stderr or ""):gsub("%s+$", "")
    if diagnostic ~= "" then
        warn(diagnostic)
    end
    local icon = result.stdout:gsub("\n$", "")
    local ok, update_error = label.update(session_id, "stack", icon)
    if not ok then
        warn("cannot label " .. session_id .. ": " .. tostring(update_error))
    end
end

-- Ask the session's focused terminal for its folder. A terminal that has not
-- reported one yet waits for its next terminal.pwd_changed.
local function show_session(session_id)
    local block_id = focused_block(session_id)
    if not block_id then
        return
    end
    local result = rex.call(terminal_pwd_method, { session_id = session_id, block_id = block_id, args = {} })
    if result and result.pwd and result.pwd ~= "" then
        show_icon(session_id, result.pwd)
    end
end

rex.on("session_created", function(_, ev)
    local session = ev.session
    if type(session) == "table" and type(session.session_id) == "string" then
        show_session(session.session_id)
    end
end)

rex.on("terminal.pwd_changed", function(ctx, ev)
    local session_id, block_id = ctx.session_id, ctx.block_id
    if not session_id or not block_id or focused_block(session_id) ~= block_id then
        return
    end
    show_icon(session_id, ev.pwd)
end)

local sessions, list_error = rex.call("session.list", {})
if not sessions then
    warn("cannot list sessions: " .. tostring(list_error))
else
    for _, session in ipairs(sessions.sessions or {}) do
        show_session(session.session_id)
    end
end
