local dir = arg[1]

local anything
anything = setmetatable({}, {
  __index = function() return anything end,
  __call = function() return anything end,
})

local writes = {}
hs = setmetatable({
  configdir = dir,
  json = { read = function() return dofile(dir .. "/config.lua") end },
  processInfo = { processID = 1 },
  window = { timeout = function(seconds) writes[#writes + 1] = "keymap " .. seconds end },
}, getmetatable(anything))

package.preload["hs.ipc"] = function() return anything end
package.preload.machands = function()
  writes[#writes + 1] = "machands 0.25"
  return anything
end

dofile(dir .. "/init.lua")

local got, want = table.concat(writes, ", "), "machands 0.25, keymap 1"
if got ~= want then
  print("FAIL the accessibility timeout is set after machands is loaded: got " .. got .. ", want " .. want)
  os.exit(1)
end
print("init: the accessibility timeout is set after machands is loaded")
