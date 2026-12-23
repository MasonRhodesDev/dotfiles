require("hs.ipc")
if hs.autoLaunch() then hs.autoLaunch(false) end
local handsFound, hands = pcall(require, "machands")
Machands = handsFound and hands or nil
if not handsFound and not tostring(hands):find("not found") then print("machands did not load: " .. tostring(hands)) end
local config = hs.json.read(hs.configdir .. "/keymap.json")
local remap = dofile(hs.configdir .. "/remap.lua")
local engine = remap.new(config)

local types, props = hs.eventtap.event.types, hs.eventtap.event.properties
local LEFT_CMD, RIGHT_CMD = 0x08, 0x10

local front = hs.application.frontmostApplication()
front = front and front:bundleID()
Watcher = hs.application.watcher.new(function(_, kind, app)
  if kind == hs.application.watcher.activated then front = app:bundleID() end
end):start()

local running = {}
local run = remap.runner(function(argv, done)
  local args = { "PATH=" .. config.path }
  for _, arg in ipairs(argv) do args[#args + 1] = arg end
  local task
  task = hs.task.new("/usr/bin/env", function()
    running[task] = nil
    done()
  end, args)
  running[task] = true
  if not task:start() then
    running[task] = nil
    done()
  end
end)


Tap = hs.eventtap.new({ types.keyDown, types.keyUp, types.systemDefined }, function(event)
  if Machands and Machands.ours(event) then return false end
  local raw
  if event:getType() == types.systemDefined then
    local system = event:systemKey()
    raw = { type = "systemDefined", systemKey = system.key, down = system.down, repeated = system["repeat"] or false }
  else
    local code = event:getKeyCode()
    raw = {
      type = event:getType() == types.keyDown and "keyDown" or "keyUp",
      keyCode = code,
      name = hs.keycodes.map[code],
      repeated = event:getProperty(props.keyboardEventAutorepeat) ~= 0,
    }
  end
  local read = engine:read(raw)
  if not read then return false end
  local flags, rawFlags = event:getFlags(), event:rawFlags()
  read.leftCmd = rawFlags & LEFT_CMD ~= 0
  read.rightCmd = rawFlags & RIGHT_CMD ~= 0
  read.ctrl = flags.ctrl or false
  read.alt = flags.alt or false
  read.shift = flags.shift or false
  read.app = front
  local what, arg, lane = engine:decide(read)
  if what == "pass" then return false end
  if what == "rewrite" then event:setFlags(arg) return false end
  if what == "run" then run(lane, arg) end
  return true
end)

local stateDir = os.getenv("HOME") .. "/.local/state/keymap"
hs.fs.mkdir(os.getenv("HOME") .. "/.local/state")
hs.fs.mkdir(stateDir)
local function arm()
  local granted = hs.accessibilityState(false)
  local file = io.open(stateDir .. "/remapper.json", "w")
  if file then
    file:write(string.format('{"accessibility":%s,"pid":%d}\n', tostring(granted), hs.processInfo.processID))
    file:close()
  end
  if granted and not Tap:isEnabled() then Tap:start() end
end

if not hs.accessibilityState(false) then hs.accessibilityState(true) end
arm()
Timer = hs.timer.doEvery(2, arm)
