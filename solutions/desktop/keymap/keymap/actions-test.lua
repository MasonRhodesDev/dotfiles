local dir = arg[1]
local windows = dofile(dir .. "/windows.lua")
local actionsModule = dofile(dir .. "/actions.lua")

local failed = 0
local function check(name, ok, got)
  if ok then return end
  failed = failed + 1
  print("FAIL " .. name .. (got and ": got " .. got or ""))
end
local function rect(x, y, w, h) return { x = x, y = y, w = w, h = h } end
local function show(f) return string.format("%g,%g %gx%g", f.x, f.y, f.w, f.h) end
local function at(name, window, want) check(name, show(window.now) == show(want), show(window.now) .. ", want " .. show(want)) end

local area = rect(0, 30, 1440, 870)
local screen = { frame = function() return area end }
local timers, focused, listed, elements, front

local app = {
  findMenuItem = function() return { enabled = true } end,
  selectMenuItem = function() return true end,
}
local function fakeWindow(id, frame, limit)
  local window = { now = frame, limit = limit or {} }
  function window:id() return id end
  function window:isFullScreen() return false end
  function window:screen() return screen end
  function window:application() return app end
  function window:frame() return rect(self.now.x, self.now.y, self.now.w, self.now.h) end
  function window:setFrame(f)
    self.now = rect(f.x, f.y, math.min(f.w, self.limit.w or f.w), math.min(f.h, self.limit.h or f.h))
  end
  function window:focus() focused = self end
  return window
end

hs = {
  window = { focusedWindow = function() return focused end, list = function() return listed end },
  screen = { mainScreen = function() return screen end },
  application = {
    applicationForPID = function(pid) return { allWindows = function() return { elements[pid] } end } end,
    frontmostApplication = function() return front end,
  },
  timer = { doAfter = function(_, run)
    local timer = { run = run }
    function timer:stop() self.run = nil end
    timers[#timers + 1] = timer
    return timer
  end },
}
local function start(window)
  timers, listed, elements, focused = {}, {}, {}, window
  return actionsModule.new(windows)
end
local function elapse()
  for _, timer in ipairs(timers) do if timer.run then timer.run() end end
  timers = {}
end

for name, limit in pairs({
  ["a window with no limit"] = {},
  ["a window with a fixed width"] = { w = 720 },
  ["a window with a fixed size"] = { w = 720, h = 500 },
}) do
  local home = rect(300, 200, 720, 500)
  local window = fakeWindow(1, home, limit)
  local actions = start(window)
  for round = 1, 2 do
    actions.fill()
    at(name .. " fills, round " .. round, window, rect(0, 30, limit.w or 1440, limit.h or 870))
    actions.fill()
    at(name .. " goes back, round " .. round, window, home)
  end
end

do
  local window = fakeWindow(1, rect(300, 200, 720, 500), { w = 720 })
  local actions = start(window)
  actions.fill()
  window.now = rect(600, 300, 500, 400)
  actions.fill()
  at("a window moved after filling fills again", window, rect(0, 30, 720, 870))
  actions.fill()
  at("and goes back to where it was moved", window, rect(600, 300, 500, 400))
end

do
  local window = fakeWindow(1, rect(300, 200, 720, 500))
  local actions = start(window)
  actions.tile("left")
  actions.fill()
  elapse()
  at("a fill right after a tile stays", window, area)
  actions.tile("left")
  actions.tile("right")
  elapse()
  at("the last of two quick tiles wins", window, rect(720, 30, 720, 870))
end

do
  local current, far = fakeWindow(1, rect(0, 30, 400, 400)), fakeWindow(3, rect(1000, 30, 400, 400))
  local actions = start(current)
  local function entry(id, x)
    return { kCGWindowNumber = id, kCGWindowOwnerPID = id, kCGWindowLayer = 0, kCGWindowAlpha = 1, kCGWindowBounds = { X = x, Y = 30, Width = 400, Height = 400 } }
  end
  listed = { entry(1, 0), entry(2, 500), entry(3, 1000) }
  elements = { [1] = current, [3] = far }
  actions.focus("right")
  check("focus passes over a window it cannot reach", focused == far)
end

for bundle, want in pairs({
  ["com.apple.finder"] = "closes the window",
  ["io.tailscale.ipn.macsys"] = "closes the window",
  ["com.example.editor"] = "quits the app",
}) do
  for _, open in ipairs({ true, false }) do
    local actions = start(nil)
    local did = {}
    local window = { close = function() did[#did + 1] = "closes the window" end }
    front = {
      bundleID = function() return bundle end,
      kill = function() did[#did + 1] = "quits the app" end,
      focusedWindow = function() return open and window or nil end,
    }
    actions.quit()
    local got = table.concat(did, " and ")
    local expected = (open or want == "quits the app") and want or ""
    check("the close key in " .. bundle .. (open and " with a window" or " without a window"), got == expected, got .. ", want " .. expected)
  end
end

if failed > 0 then os.exit(1) end
print("actions: fill goes back for every kind of window, tiles do not undo later keys, focus finds a reachable window, the close key keeps Finder and Tailscale running")
