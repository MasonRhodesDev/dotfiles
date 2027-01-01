require("hs.ipc")
if hs.autoLaunch() then hs.autoLaunch(false) end
local handsFound, hands = pcall(require, "machands")
Machands = handsFound and hands or nil
if not handsFound and not tostring(hands):find("not found") then print("machands did not load: " .. tostring(hands)) end
local config = hs.json.read(hs.configdir .. "/keymap.json")
local remap = dofile(hs.configdir .. "/remap.lua")
local engine = remap.new(config)
local windows = dofile(hs.configdir .. "/windows.lua")
local actionsModule = dofile(hs.configdir .. "/actions.lua")
local actions = actionsModule.new(windows)
hs.window.animationDuration = 0
hs.window.timeout(1)

local types, props = hs.eventtap.event.types, hs.eventtap.event.properties
local LEFT_CMD, RIGHT_CMD = 0x08, 0x10

local front = hs.application.frontmostApplication()
front = front and front:bundleID()
Watcher = hs.application.watcher.new(function(_, kind, app)
  if kind == hs.application.watcher.activated then front = app:bundleID() end
end):start()

local running = {}
local run = remap.runner(function(argv, done)
  local task
  task = hs.task.new(argv[1], function()
    running[task] = nil
    done()
  end, { table.unpack(argv, 2) })
  local env = task:environment()
  env.PATH = config.path
  task:setEnvironment(env)
  running[task] = true
  if not task:start() then
    running[task] = nil
    done()
  end
end)

local calls = {}
local function call(what)
  local timer
  timer = hs.timer.doAfter(0, function()
    calls[timer] = nil
    actions[what[1]](table.unpack(what, 2))
  end)
  calls[timer] = true
end

local function fromMachands(event) return Machands and Machands.ours(event) or false end
local held = { left = false, right = false }
Drag = dofile(hs.configdir .. "/drag.lua").new(windows, actionsModule, held, fromMachands, function() return engine:isRemoteScreen(front) end)

Tap = hs.eventtap.new({ types.keyDown, types.keyUp, types.systemDefined, types.flagsChanged }, function(event)
  if fromMachands(event) then return false end
  if event:getType() == types.flagsChanged then
    local flags = event:rawFlags()
    held.left, held.right = flags & LEFT_CMD ~= 0, flags & RIGHT_CMD ~= 0
    return false
  end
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
  read.fn = flags.fn or false
  read.app = front
  local what, arg, lane = engine:decide(read)
  if what == "pass" then return false end
  if what == "rewrite" then event:setFlags(arg) return false end
  if what == "press" then
    event:setKeyCode(hs.keycodes.map[arg.key])
    event:rawFlags(arg.flags)
    return false
  end
  if what == "call" then call(arg) end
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
  if granted then Drag.arm() end
end

if not hs.accessibilityState(false) then hs.accessibilityState(true) end
arm()
Timer = hs.timer.doEvery(2, arm)
