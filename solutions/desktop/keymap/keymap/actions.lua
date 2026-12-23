local M = {}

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

function M.new(windows)
  local actions = {}
  local beforeFill = {}

  function actions.focus(direction)
    local current = hs.window.focusedWindow()
    local from = current and current:frame() or hs.screen.mainScreen():frame()
    local others = {}
    for _, entry in ipairs(M.onScreen()) do
      local real = entry.layer == 0 and entry.alpha > 0 and entry.frame.w > 60 and entry.frame.h > 60
      if real and not (current and entry.id == current:id()) then others[#others + 1] = entry end
    end
    local target = windows.toward(direction, from, others)
    local window = target and M.element(target)
    if window then window:focus() end
  end

  function actions.tile(direction)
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
    actions.settling = hs.timer.doAfter(0.4, function()
      if not windows.close(window:frame(), half) then window:setFrame(half, 0) end
    end)
  end

  function actions.fill()
    local window = hs.window.focusedWindow()
    if not window or window:isFullScreen() then return end
    local frame, screen, id = window:frame(), window:screen():frame(), window:id()
    if windows.close(frame, screen) then
      if beforeFill[id] then window:setFrame(beforeFill[id], 0) end
      beforeFill[id] = nil
      return
    end
    beforeFill[id] = { x = frame.x, y = frame.y, w = frame.w, h = frame.h }
    window:setFrame(screen, 0)
  end

  function actions.quit()
    local app = hs.application.frontmostApplication()
    if not app then return end
    if app:bundleID() ~= "com.apple.finder" then app:kill() return end
    local window = app:focusedWindow()
    if window then window:close() end
  end

  return actions
end

return M
