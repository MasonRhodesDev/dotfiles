local dir = arg[1]
local windows = dofile(dir .. "/windows.lua")

local CMD, CTRL = 0x100008, 0x40001
local types = { leftMouseDown = 1, leftMouseUp = 2, rightMouseDown = 3, rightMouseUp = 4, mouseMoved = 5, leftMouseDragged = 6, rightMouseDragged = 7 }
local names = {}
for name, number in pairs(types) do names[number] = name end

local taps, timers, window, settled
local remoteScreen = false
local function newEvent(type, x, y, flags)
  local event = { type = type, x = x, y = y, flags = flags }
  function event:getType() return self.type end
  function event:location() return { x = self.x, y = self.y } end
  function event:copy() return newEvent(self.type, self.x, self.y, self.flags) end
  function event:rawFlags(set) if set then self.flags = set end return self.flags end
  function event:getFlags() return { cmd = self.flags & 0x100000 ~= 0, ctrl = self.flags & 0x40000 ~= 0 } end
  return event
end

hs = {
  eventtap = {
    event = { types = types, newMouseEvent = function(type, p) return newEvent(type, p.x, p.y, 0) end },
    new = function(list, handle)
      local tap = { handles = {}, handle = handle }
      for _, type in ipairs(list) do tap.handles[type] = true end
      function tap:start()
        self:stop()
        table.insert(taps, 1, self)
      end
      function tap:stop() for i, other in ipairs(taps) do if other == self then table.remove(taps, i) end end end
      function tap:isEnabled() for _, other in ipairs(taps) do if other == self then return true end end return false end
      return tap
    end,
  },
  screen = { allScreens = function()
    return { {
      fullFrame = function() return { x = 0, y = 0, w = 1440, h = 900 } end,
      frame = function() return { x = 0, y = 30, w = 1440, h = 870 } end,
    } }
  end },
  timer = { doEvery = function(_, run)
    local timer = { run = run }
    timers[timer] = true
    function timer:stop() timers[self] = nil end
    return timer
  end },
}

local function setup()
  taps, timers, settled = {}, {}, 0
  window = { frame = { x = 100, y = 100, w = 400, h = 300 } }
  local element = {}
  function element:setSize(size) window.frame.w, window.frame.h = size.w, size.h end
  function element:setTopLeft(p) window.frame.x, window.frame.y = p.x, p.y end
  function element:size() return { w = window.frame.w, h = window.frame.h } end
  local actions = {
    onScreen = function()
      local f = window.frame
      return { { id = 1, layer = 0, alpha = 1, frame = { x = f.x, y = f.y, w = f.w, h = f.h } } }
    end,
    element = function() return element end,
    stopSettling = function() settled = settled + 1 end,
  }
  local drag = dofile(dir .. "/drag.lua").new(windows, actions, { left = true, right = false }, function() return false end, function() return remoteScreen end)
  drag.arm()
  return drag
end

local received
local function deliver(event, from)
  local order = { table.unpack(taps) }
  for i = from or 1, #order do
    local tap = order[i]
    if tap.handles[event.type] then
      local drop, posted = tap.handle(event)
      if drop then
        for _, other in ipairs(posted or {}) do
          local copy = other:copy()
          local remaining = { table.unpack(order, i + 1) }
          local passed = true
          for _, later in ipairs(remaining) do
            if later.handles[copy.type] and later.handle(copy) then passed = false end
          end
          if passed then received[#received + 1] = names[copy.type] .. (copy.flags & 0x40000 ~= 0 and "+ctrl" or "") end
        end
        return
      end
    end
  end
  received[#received + 1] = names[event.type] .. (event.flags & 0x40000 ~= 0 and "+ctrl" or "")
end
local function send(type, x, y, flags) deliver(newEvent(types[type], x, y, flags or CMD)) end
local function tick() for timer in pairs(timers) do timer.run() end end

local failed = 0
local function expect(name, want)
  local got = table.concat(received, " ")
  if got ~= want then
    failed = failed + 1
    print("FAIL " .. name .. ": the app got [" .. got .. "], want [" .. want .. "]")
  end
end
local function check(name, ok)
  if ok then return end
  failed = failed + 1
  print("FAIL " .. name)
end
local function idle(name, drag)
  tick() tick()
  check(name .. ": no timer and no motion tap is left", not next(timers) and not drag.motion:isEnabled())
end
local function case(name, play, want)
  received = {}
  local drag = setup()
  play(drag)
  expect(name, want)
  idle(name, drag)
end

for _, button in ipairs({ "left", "right" }) do
  case("a " .. button .. " click", function()
    send(button .. "MouseDown", 200, 200)
    send(button .. "MouseDragged", 201, 201)
    send(button .. "MouseUp", 201, 201)
  end, button .. "MouseDown " .. button .. "MouseUp")
  case("a " .. button .. " drag in the menu bar", function()
    send(button .. "MouseDown", 200, 10)
    send(button .. "MouseDragged", 220, 10)
    send(button .. "MouseDragged", 240, 10)
    send(button .. "MouseUp", 240, 10)
  end, ("%sMouseDown %sMouseDragged %sMouseDragged %sMouseUp"):gsub("%%s", button))
end
case("a move", function()
  send("leftMouseDown", 200, 200)
  send("leftMouseDragged", 220, 200)
  send("leftMouseDragged", 240, 200)
  send("leftMouseUp", 240, 200)
end, "leftMouseDown+ctrl leftMouseDragged+ctrl leftMouseDragged+ctrl leftMouseUp+ctrl")
check("a drag stops a waiting tile check", settled == 1)
case("a move whose button up was lost", function()
  send("leftMouseDown", 200, 200)
  send("leftMouseDragged", 220, 200)
  send("mouseMoved", 230, 200)
end, "leftMouseDown+ctrl leftMouseDragged+ctrl leftMouseUp mouseMoved")
case("a resize", function()
  send("rightMouseDown", 450, 350)
  send("rightMouseDragged", 470, 360)
  send("rightMouseDragged", 500, 380)
  send("rightMouseUp", 500, 380)
end, "")
check("the corner follows the pointer", window.frame.w == 450 and window.frame.h == 330)
case("a click after a resize whose button up was lost", function()
  send("rightMouseDown", 450, 350)
  send("rightMouseDragged", 470, 360)
  tick()
  send("rightMouseDown", 470, 360)
  send("rightMouseUp", 470, 360)
end, "rightMouseDown rightMouseUp")
case("the other button during a resize", function()
  send("rightMouseDown", 450, 350)
  send("rightMouseDragged", 470, 360)
  send("leftMouseDown", 470, 360)
  send("leftMouseUp", 470, 360)
  send("rightMouseUp", 470, 360)
end, "leftMouseDown leftMouseUp")

remoteScreen = true
for _, button in ipairs({ "left", "right" }) do
  case("a " .. button .. " drag in a remote screen", function()
    send(button .. "MouseDown", 200, 200)
    send(button .. "MouseDragged", 220, 200)
    send(button .. "MouseUp", 220, 200)
  end, ("%sMouseDown %sMouseDragged %sMouseUp"):gsub("%%s", button))
end
case("a move that reaches a remote screen before the button is up", function()
  remoteScreen = false
  send("leftMouseDown", 200, 200)
  send("leftMouseDragged", 220, 200)
  remoteScreen = true
  send("leftMouseUp", 220, 200)
end, "leftMouseDown+ctrl leftMouseDragged+ctrl leftMouseUp+ctrl")

if failed > 0 then os.exit(1) end
print("drag: clicks arrive whole, moves and resizes end, and a lost button up does not eat the next click")
