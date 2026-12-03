-- rex-stack-icon options.
--
-- `setup(opts)` takes the table that ~/.config/rex/rex-stack-icon/config.lua
-- returns and gives back the options daemon.lua runs with:
--
--   icons  "nerd" (default) or "emoji": the icon set the detector reports.
--          An unknown name keeps the default; the daemon logs the detector's diagnostic.
local M = {}

local defaults = { icons = "nerd" }

function M.setup(opts)
    opts = opts or {}
    if type(opts) ~= "table" then
        error("rex-stack-icon: options must be a table", 0)
    end
    if opts.icons ~= nil and type(opts.icons) ~= "string" then
        error("rex-stack-icon: icons must be a string", 0)
    end
    return { icons = opts.icons or defaults.icons }
end

return M
