local M = {}

local function middle(f) return f.x + f.w / 2, f.y + f.h / 2 end

local axes = {
  left = { along = "x", sign = -1 },
  right = { along = "x", sign = 1 },
  up = { along = "y", sign = -1 },
  down = { along = "y", sign = 1 },
}

local function contains(f, x, y)
  return x >= f.x and x < f.x + f.w and y >= f.y and y < f.y + f.h
end

local function nearest(direction, from, windows, allowed)
  local axis = axes[direction]
  local fromX, fromY = middle(from)
  local best, bestCost
  for _, window in ipairs(windows) do
    local x, y = middle(window.frame)
    local dx, dy = x - fromX, y - fromY
    local ahead = (axis.along == "x" and dx or dy) * axis.sign
    local aside = math.abs(axis.along == "x" and dy or dx)
    local cost = ahead + 2 * aside
    if ahead > 1 and allowed(window.frame) and (not best or cost < bestCost) then best, bestCost = window, cost end
  end
  return best
end

function M.toward(direction, from, windows)
  local x, y = middle(from)
  return nearest(direction, from, windows, function(f) return not contains(f, x, y) end)
    or nearest(direction, from, windows, function() return true end)
end

function M.half(direction, screen)
  local half = { x = screen.x, y = screen.y, w = screen.w, h = screen.h }
  if axes[direction].along == "x" then half.w = screen.w / 2 else half.h = screen.h / 2 end
  if direction == "right" then half.x = screen.x + half.w end
  if direction == "down" then half.y = screen.y + half.h end
  return half
end

function M.close(a, b, slack)
  slack = slack or 24
  for _, side in ipairs({ "x", "y", "w", "h" }) do
    if math.abs(a[side] - b[side]) > slack then return false end
  end
  return true
end

function M.at(point, windows)
  for _, window in ipairs(windows) do
    if contains(window.frame, point.x, point.y) then return window end
  end
end

function M.grip(frame, point)
  local x, y = middle(frame)
  return { left = point.x < x, top = point.y < y }
end

function M.resized(frame, grip, dx, dy)
  local w = math.max(frame.w + (grip.left and -dx or dx), 120)
  local h = math.max(frame.h + (grip.top and -dy or dy), 80)
  return M.anchored(frame, grip, { w = w, h = h })
end

function M.anchored(frame, grip, size)
  return {
    x = grip.left and frame.x + frame.w - size.w or frame.x,
    y = grip.top and frame.y + frame.h - size.h or frame.y,
    w = size.w,
    h = size.h,
  }
end

function M.gesture(threshold)
  local gesture = {}
  local origin, moving
  function gesture.press(point) origin, moving = point, false end
  function gesture.move(point)
    if not origin then return "idle" end
    if moving then return "drag" end
    local dx, dy = point.x - origin.x, point.y - origin.y
    if dx * dx + dy * dy < threshold * threshold then return "wait" end
    moving = true
    return "start"
  end
  function gesture.release()
    local was = not origin and "idle" or moving and "drag" or "click"
    origin, moving = nil, false
    return was
  end
  return gesture
end

return M
