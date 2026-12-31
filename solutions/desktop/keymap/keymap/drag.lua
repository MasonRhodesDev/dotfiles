local M = {}

local CTRL = 0x40001
local FRAME = 1 / 60

function M.new(windows, actions, held, ignore, inRemoteScreen)
  local types = hs.eventtap.event.types
  local gesture = windows.gesture(4)
  local drag = {}
  local current, follow

  local function stopFollowing()
    if follow then follow:stop() follow = nil end
  end

  local function finish()
    gesture.release()
    if current and current.job then current.job.done = true end
    current = nil
    if drag.motion then drag.motion:stop() end
  end

  local function target(point)
    for _, screen in ipairs(hs.screen.allScreens()) do
      local full, usable = screen:fullFrame(), screen:frame()
      if windows.at(point, { { frame = full } }) and point.y < usable.y then return nil end
    end
    local above = {}
    for _, entry in ipairs(actions.onScreen()) do
      if entry.alpha > 0 and entry.layer >= 0 then above[#above + 1] = entry end
    end
    local hit = windows.at(point, above)
    return hit and hit.layer == 0 and hit or nil
  end

  local function resize(entry, origin)
    local job = { origin = origin, point = origin, frame = entry.frame, grip = windows.grip(entry.frame, origin) }
    stopFollowing()
    local window, applied
    follow = hs.timer.doEvery(FRAME, function()
      window = window or actions.element(entry)
      if not window then stopFollowing() return end
      local point = job.point
      if point ~= applied then
        applied = point
        local want = windows.resized(job.frame, job.grip, point.x - origin.x, point.y - origin.y)
        window:setSize({ w = want.w, h = want.h })
        if job.grip.left or job.grip.top then
          local place = windows.anchored(job.frame, job.grip, window:size())
          window:setTopLeft({ x = place.x, y = place.y })
        end
      elseif job.done then
        stopFollowing()
      end
    end)
    return job
  end

  local function withCtrl(event)
    event:rawFlags(event:rawFlags() | CTRL)
    return event
  end

  local function begin(event)
    actions.stopSettling()
    local entry = target(current.origin)
    if not entry then
      current.mode = "plain"
      return true, { current.down, event:copy() }
    end
    if current.button == "right" then
      current.mode = "resize"
      current.job = resize(entry, current.origin)
      current.job.point = event:location()
      return true
    end
    current.mode = "move"
    return true, { withCtrl(current.down), withCtrl(event:copy()) }
  end

  local function release(event)
    local was, mode, down, job = gesture.release(), current.mode, current.down, current.job
    if was == "drag" and mode == "resize" then
      job.point = event:location()
      finish()
      return true
    end
    finish()
    if was == "click" then return true, { down, event:copy() } end
    if mode == "move" then withCtrl(event) end
    return false
  end

  local function lost(event)
    local mode, button = current.mode, current.button
    finish()
    if mode == "move" or mode == "plain" then
      local up = button == "left" and types.leftMouseUp or types.rightMouseUp
      return true, { hs.eventtap.event.newMouseEvent(up, event:location()), event:copy() }
    end
    return false
  end

  drag.motion = hs.eventtap.new({
    types.leftMouseDragged, types.rightMouseDragged, types.mouseMoved,
  }, function(event)
    if not current or ignore(event) then return false end
    local type = event:getType()
    if type == types.mouseMoved then return lost(event) end
    if (type == types.leftMouseDragged) ~= (current.button == "left") then return false end
    local step = gesture.move(event:location())
    if step == "wait" then return true end
    if step == "start" then return begin(event) end
    if current.mode == "resize" then
      current.job.point = event:location()
      return true
    end
    if current.mode == "move" then withCtrl(event) end
    return false
  end)

  drag.buttons = hs.eventtap.new({
    types.leftMouseDown, types.rightMouseDown, types.leftMouseUp, types.rightMouseUp,
  }, function(event)
    local type = event:getType()
    if type == types.leftMouseUp or type == types.rightMouseUp then
      if not current or ignore(event) or (type == types.leftMouseUp) ~= (current.button == "left") then return false end
      return release(event)
    end
    if not held.left or ignore(event) or inRemoteScreen() then return false end
    local flags = event:getFlags()
    if not flags.cmd or held.right or flags.ctrl or flags.alt or flags.shift then return false end
    local button = type == types.leftMouseDown and "left" or "right"
    if current then
      if current.mode == "plain" or current.button ~= button then return false end
      finish()
    end
    current = { button = button, down = event:copy(), origin = event:location() }
    gesture.press(current.origin)
    drag.motion:start()
    return true
  end)

  function drag.arm()
    if not drag.buttons:isEnabled() then
      if current then finish() end
      drag.buttons:start()
    end
  end

  return drag
end

return M
