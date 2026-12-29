-- Check whether Rex can show the inbox pane, and add it when the user agrees.
--
--   rex do setup.lua                 only report
--   rex do setup.lua install=true    add the pane to the Rex config, or update it
--
-- Returns a state: "ready", "missing", "outdated" (an older copy is installed) or
-- "unsupported" (this version of Rex has no custom blocks).

if not rex.fs then return { state = "unsupported" } end

local MARK = "-- Managed by rex-conductor."
local LINES = '\n-- rex-conductor: the inbox pane for /conduct\nrex.plugin { name = "conductor", module = "conductor" }\n'

local config = os.getenv("REX_CONFIG")
  or (os.getenv("XDG_CONFIG_HOME") or os.getenv("HOME") .. "/.config") .. "/rex/init.lua"
local folder = config:match("^(.*)/") .. "/conductor"
local target = folder .. "/init.lua"

-- Plain io, because it writes through a symlink instead of replacing it, and
-- people often link their config from a dotfiles folder.
local function write(path, text)
  local file = assert(io.open(path, "w"))
  file:write(text)
  file:close()
end

-- The process ID of the pane's plugin, or nil when it isn't running.
local function running()
  local status = assert(rex.call("server.status"))
  for _, plugin in ipairs(status.plugins or {}) do
    if plugin.name == "conductor" and not plugin.availability then return plugin.pid end
  end
end

local source = assert(rex.fs.read(rex.fs.script_dir() .. "/inbox/init.lua"))
local installed, original = rex.fs.read(target), rex.fs.read(config)

local before = running()
local state = not before and "missing" or installed == source and "ready" or "outdated"
if not rex.args.install or state == "ready" then return { state = state, config = config } end

if installed and installed:sub(1, #MARK) ~= MARK then
  error(target .. " already exists and isn't from rex-conductor, so nothing was changed.", 0)
end

rex.fs.mkdir(folder)
write(target, source)
if not (original or ""):find('module = "conductor"', 1, true) then write(config, (original or "") .. LINES) end
rex.call("server.config_reload")

for _ = 1, 10 do
  rex.sleep(0.5)
  local now = running()
  if now and now ~= before then return { state = "ready", config = config } end
end

-- It didn't start, so put everything back.
if installed then
  write(target, installed)
else
  os.remove(target)
  os.remove(folder)
end
if original then write(config, original) else os.remove(config) end
rex.call("server.config_reload")
error("Rex couldn't start the inbox pane, so the config is back as it was.", 0)
