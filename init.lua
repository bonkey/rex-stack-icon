-- rex-stack-icon options.
--
-- `setup(opts)` takes the table that ~/.config/rex/rex-stack-icon/config.lua
-- returns and gives back the options daemon.lua runs with:
--
--   icons  "nerd" (default) or "emoji": the icon set the detector reports.
--          An unknown name keeps the default; the daemon logs the detector's diagnostic.
local M = {}

local defaults = { icons = "nerd" }

-- init.lua is also required from the user's ~/.config/rex/init.lua, where
-- there may be no daemon `rex` global: warn only when Rex is there to log.
local function warn(message)
    if rex and rex.log then
        rex.log("warn", "rex-stack-icon: " .. message)
    end
end

function M.setup(opts)
    opts = opts or {}
    if type(opts) ~= "table" then
        warn("options must be a table")
        opts = {}
    end
    if opts.icons ~= nil and type(opts.icons) ~= "string" then
        warn("icons must be a string")
        opts = {}
    end
    return { icons = opts.icons or defaults.icons }
end

return M
