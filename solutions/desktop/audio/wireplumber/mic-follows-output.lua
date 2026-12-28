local STARTUP_SETTLE_MS = 5000
local CHANGE_SETTLE_MS = 1000
local EFFECTIVE_SINK = "default.audio.sink"
local CONFIGURED_SOURCE = "default.configured.audio.source"

local state = State ("mic-follows-output")
local remembered = state:load ()
local pending = nil
local mic_picked_while_pending = false

local nodes = ObjectManager {
  Interest { type = "node", Constraint { "media.class", "c", "Audio/Sink", "Audio/Source", "Audio/Source/Virtual" } }
}
local devices = ObjectManager { Interest { type = "device" } }
local metadatas = ObjectManager {
  Interest { type = "metadata", Constraint { "metadata.name", "=", "default" } }
}

local function default_name (metadata, key)
  local value = metadata:find (0, key)
  return value and Json.Raw (value):parse ().name
end

local function route_params (device, id)
  local routes = {}
  for param in device:iterate_params (id) do
    local parsed = param:parse ()
    if parsed.pod_type == "Object" and parsed.object_id == id then
      table.insert (routes, parsed.properties)
    end
  end
  return routes
end

local function port_plugged_in (device, profile_device)
  for _, route in ipairs (route_params (device, "Route")) do
    if route.device == profile_device then
      return route.available ~= "no"
    end
  end
  local matched = false
  for _, route in ipairs (route_params (device, "EnumRoute")) do
    for _, supported in ipairs (route.devices or {}) do
      if supported == profile_device then
        matched = true
        if route.available ~= "no" then
          return true
        end
      end
    end
  end
  return not matched
end

local function mic_usable (props)
  local profile_device = tonumber (props ["card.profile.device"])
  local device = devices:lookup { Constraint { "bound-id", "=", tonumber (props ["device.id"]), type = "gobject" } }
  return not profile_device or not device or port_plugged_in (device, profile_device)
end

local function mic_beside (sink_name)
  local sink = nodes:lookup { Constraint { "node.name", "=", sink_name }, Constraint { "media.class", "=", "Audio/Sink" } }
  local device_id = sink and sink.properties ["device.id"]
  if not device_id then
    return nil
  end
  local best, best_priority = nil, -1
  for node in nodes:iterate () do
    local props = node.properties
    local priority = tonumber (props ["priority.session"]) or 0
    if props ["media.class"] ~= "Audio/Sink" and props ["device.id"] == device_id
        and priority > best_priority and mic_usable (props) then
      best, best_priority = props ["node.name"], priority
    end
  end
  return best
end

local function follow (metadata)
  local sink = default_name (metadata, EFFECTIVE_SINK)
  if not sink or sink == remembered.sink then
    return
  end
  local first_run = remembered.sink == nil
  remembered.sink = sink
  state:save (remembered)
  if first_run or mic_picked_while_pending then
    return
  end
  local mic = mic_beside (sink)
  print (sink .. " -> " .. (mic or "mic unchanged"))
  if mic then
    metadata:set (0, CONFIGURED_SOURCE, "Spa:String:JSON", Json.Object { name = mic }:to_string ())
  end
end

local function schedule (metadata, delay)
  if pending then
    pending:destroy ()
  else
    mic_picked_while_pending = false
  end
  pending = Core.timeout_add (delay, function ()
    pending = nil
    follow (metadata)
    return false
  end)
end

local settle_ms = STARTUP_SETTLE_MS

metadatas:connect ("object-added", function (_, metadata)
  metadata:connect ("changed", function (_, _, key)
    if key == EFFECTIVE_SINK then
      schedule (metadata, settle_ms)
    elseif key == CONFIGURED_SOURCE and pending then
      mic_picked_while_pending = true
    end
  end)
  schedule (metadata, STARTUP_SETTLE_MS)
  Core.timeout_add (STARTUP_SETTLE_MS, function ()
    settle_ms = CHANGE_SETTLE_MS
    return false
  end)
end)

nodes:activate ()
devices:activate ()
metadatas:activate ()
