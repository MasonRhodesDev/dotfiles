local M = {}

local closesWindow = { ["com.apple.finder"] = true, ["io.tailscale.ipn.macsys"] = true }
local menuNames = { left = "Left", right = "Right", up = "Top", down = "Bottom" }

function M.onScreen(raw)
  local windows = {}
  for _, entry in ipairs(raw or hs.window.list(true) or {}) do
    local b = entry.kCGWindowBounds
    windows[#windows + 1] = {
      id = entry.kCGWindowNumber,
      pid = entry.kCGWindowOwnerPID,
      owner = entry.kCGWindowOwnerName,
      layer = entry.kCGWindowLayer,
      alpha = entry.kCGWindowAlpha,
      frame = { x = b.X, y = b.Y, w = b.Width, h = b.Height },
    }
  end
  return windows
end

function M.element(entry)
  local app = hs.application.applicationForPID(entry.pid)
  for _, window in ipairs(app and app:allWindows() or {}) do
    if window:id() == entry.id then return window end
  end
end

local settling

function M.stopSettling()
  if settling then settling:stop() end
  settling = nil
end

local function plain(f) return { x = f.x, y = f.y, w = f.w, h = f.h } end

function M.new(windows)
  local actions = {}
  local fills = {}

  function actions.focus(direction)
    local current = hs.window.focusedWindow()
    local from = current and current:frame() or hs.screen.mainScreen():frame()
    local others = {}
    for _, entry in ipairs(M.onScreen()) do
      local real = entry.layer == 0 and entry.alpha > 0 and entry.frame.w > 60 and entry.frame.h > 60
      if real and not (current and entry.id == current:id()) then others[#others + 1] = entry end
    end
    local target = windows.toward(direction, from, others)
    while target do
      local window = M.element(target)
      if window then window:focus() return end
      for i, entry in ipairs(others) do
        if entry == target then table.remove(others, i) break end
      end
      target = windows.toward(direction, from, others)
    end
  end

  function actions.tile(direction)
    M.stopSettling()
    local window = hs.window.focusedWindow()
    if not window or window:isFullScreen() then return end
    local half = windows.half(direction, window:screen():frame())
    local app = window:application()
    local path = { "Window", "Move & Resize", menuNames[direction] }
    local item = app:findMenuItem(path)
    if not (item and item.enabled and app:selectMenuItem(path)) then
      window:setFrame(half, 0)
      return
    end
    settling = hs.timer.doAfter(0.4, function()
      if not windows.close(window:frame(), half) then window:setFrame(half, 0) end
    end)
  end

  function actions.fill()
    M.stopSettling()
    local window = hs.window.focusedWindow()
    if not window or window:isFullScreen() then return end
    local frame, screen, id = window:frame(), window:screen():frame(), window:id()
    local fill = fills[id]
    fills[id] = nil
    if fill and (windows.close(frame, fill.after) or windows.close(frame, screen)) then
      window:setFrame(fill.before, 0)
      return
    end
    if windows.close(frame, screen) then return end
    local before = plain(frame)
    window:setFrame(screen, 0)
    fills[id] = { before = before, after = plain(window:frame()) }
  end

  function actions.quit()
    local app = hs.application.frontmostApplication()
    if not app then return end
    if not closesWindow[app:bundleID()] then app:kill() return end
    local window = app:focusedWindow()
    if window then window:close() end
  end

  return actions
end

return M
