local windows = dofile(arg[1] .. "/windows.lua")

local function same(name, got, want)
  assert(got == want, string.format("%s: got %s, want %s", name, tostring(got), tostring(want)))
end
local function rect(x, y, w, h) return { x = x, y = y, w = w, h = h } end
local function sameRect(name, got, want)
  for _, side in ipairs({ "x", "y", "w", "h" }) do same(name .. " " .. side, got[side], want[side]) end
end

local left = { id = 1, frame = rect(0, 0, 700, 900) }
local topRight = { id = 2, frame = rect(700, 0, 700, 450) }
local bottomRight = { id = 3, frame = rect(700, 450, 700, 450) }
local all = { left, topRight, bottomRight }
same("left of the top right", windows.toward("left", topRight.frame, all), left)
same("below the top right", windows.toward("down", topRight.frame, all), bottomRight)
same("above the bottom right", windows.toward("up", bottomRight.frame, all), topRight)
same("nothing right of the right edge", windows.toward("right", topRight.frame, all), nil)
same("a window on top of itself is no neighbour", windows.toward("left", left.frame, { left, { frame = left.frame } }), nil)
same("the front one of two equal neighbours", windows.toward("right", left.frame, { topRight, { frame = topRight.frame } }), topRight)
local behind = { id = 4, frame = rect(5, 45, 1430, 849) }
local small, neighbour = { frame = rect(50, 200, 500, 400) }, { frame = rect(800, 200, 500, 400) }
same("a neighbour wins over the big window behind both", windows.toward("right", small.frame, { small, neighbour, behind }), neighbour)
same("the big window behind is reached when nothing else is there", windows.toward("right", small.frame, { small, behind }), behind)

local screen = rect(0, 30, 1440, 870)
sameRect("left half", windows.half("left", screen), rect(0, 30, 720, 870))
sameRect("right half", windows.half("right", screen), rect(720, 30, 720, 870))
sameRect("top half", windows.half("up", screen), rect(0, 30, 1440, 435))
sameRect("bottom half", windows.half("down", screen), rect(0, 465, 1440, 435))
same("nearly the same frame", windows.close(rect(0, 30, 720, 870), rect(4, 34, 712, 862)), true)
same("another frame", windows.close(rect(0, 30, 720, 870), rect(0, 30, 1440, 870)), false)

same("the front window under the pointer", windows.at({ x = 750, y = 10 }, { topRight, { frame = screen } }), topRight)
same("no window under the pointer", windows.at({ x = 5000, y = 10 }, all), nil)

local frame = rect(100, 100, 400, 300)
local bottomRightGrip = windows.grip(frame, { x = 450, y = 350 })
local topLeftGrip = windows.grip(frame, { x = 150, y = 150 })
sameRect("the bottom right corner follows", windows.resized(frame, bottomRightGrip, 50, 20), rect(100, 100, 450, 320))
sameRect("the top left corner follows", windows.resized(frame, topLeftGrip, 50, 20), rect(150, 120, 350, 280))
sameRect("it stops at a small size and the other corner stays", windows.resized(frame, topLeftGrip, 900, 900), rect(380, 320, 120, 80))
sameRect("a window that refuses the size keeps its other corner", windows.anchored(frame, topLeftGrip, { w = 380, h = 290 }), rect(120, 110, 380, 290))

local gesture = windows.gesture(4)
same("a move with nothing pressed", gesture.move({ x = 0, y = 0 }), "idle")
same("a release with nothing pressed", gesture.release(), "idle")
gesture.press({ x = 10, y = 10 })
same("a shaky hand", gesture.move({ x = 12, y = 11 }), "wait")
same("is still a click", gesture.release(), "click")
gesture.press({ x = 10, y = 10 })
same("past a few pixels", gesture.move({ x = 14, y = 10 }), "start")
same("it drags", gesture.move({ x = 11, y = 10 }), "drag")
same("and ends as a drag", gesture.release(), "drag")
same("once", gesture.release(), "idle")

print("windows: focus by direction, halves, resize corners and the click or drag choice behave")
