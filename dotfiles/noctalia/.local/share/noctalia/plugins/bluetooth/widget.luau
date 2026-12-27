--!nonstrict
-- Bluetooth icon. A device slides out of it for POP_MS when it connects, first with its
-- name, and all the connected ones while the pointer is on it: icon and battery, or the
-- name if the battery is unknown. AirPods also show their case. The tooltip lists everything.
--
--   (bluetooth)   ->   (bluetooth) (pods) 80% (case) 55% (keyboard) 90%
--
-- A bolt follows a level that's charging. A level is a reading, so it's in the secondary
-- colour like the bar's others, and red at low_level or below.
--
-- Part of the dotfiles, under the repo's GPL-3.0 license (LICENSE at the repo root).

local devices = require("./devices.luau")

-- About 5 s in all: noctalia's timer adds up to 0.5 s, and sliding back 0.4 s.
local POP_MS = 4200
local NAME_MS = 1800 -- of which it shows the name, before the battery
-- Keyboards, mice and the like sleep and reconnect all day: they pop only after being gone
-- this long.
local AWAY_MS = 600000
local FRAME_MS = 16
local IDLE_MS = 3600000 -- nothing to do until hovered or told of a change
-- Part of the way left that each frame slides; all of it with animations off.
local EASE = noctalia.getSetting("shell.animation.enabled") ~= false and 0.25 or 1
local GAP = 4
local GLYPH = 16
local BOLT = 11
local NAME_WIDTH = 140 -- longer names are cut
local ADVANCE = 8 -- about a character's width: it only times the slide
local LOW_LEVEL = noctalia.getConfig("low_level")
local SHOW_CASE = noctalia.getConfig("show_case")

local bt = { devices = {} }
local connected = {} -- id -> true
-- id -> when it disconnected. Shared, as a config reload starts this script anew.
local goneMs = noctalia.state.get("bluetooth_gone") or {}
local shown = {} -- id -> true for what slides out, or nil for all
local hovered = false
local popUntil = 0
local naming = false -- in the NAME_MS of a pop
local out = 0 -- px of it that's out

-- What slides out, and its width.
local function content()
  local kids, width = {}, 0
  local function add(node, w)
    table.insert(kids, node)
    width += GAP + w
  end
  local function addLevel(glyph, part, name)
    local low = part and not part[2] and part[1] <= LOW_LEVEL
    local color = low and "error" or nil -- nil: the bar's own colour
    local text = part and devices.percent(part) or name
    add(ui.glyph({ name = glyph, size = GLYPH, color = color }), GLYPH)
    add(ui.label({ text = text, color = color or part and "secondary", maxLines = 1, maxWidth = NAME_WIDTH }),
      math.min(NAME_WIDTH, (utf8.len(text) or #text) * ADVANCE))
    if part and part[2] then
      add(ui.glyph({ name = "bolt", size = BOLT }), BOLT)
    end
  end
  for _, d in ipairs(bt.devices) do
    if not shown or shown[d.id] then
      local main = not naming and devices.main(d)
      addLevel(devices.glyph(d), main, d.name)
      if main and d.battery.case and SHOW_CASE then
        addLevel("device-airpods-case", d.battery.case)
      end
    end
  end
  return kids, width
end

-- `width` is what the kids take when they are all out: they fade in on the way there.
local function draw(kids, width, sliding)
  barWidget.setVisible(bt.power ~= nil) -- nil: no adapter
  local icon = not bt.power and "bluetooth-off" or #bt.devices > 0 and "bluetooth-connected" or "bluetooth"
  local vertical = barWidget.isVertical()
  local lane = vertical and ui.column or ui.row
  local all = { ui.glyph({ name = icon, size = GLYPH }) }
  if out > 0 and #kids > 0 then
    all[2] = lane({ gap = GAP, align = "center", opacity = math.min(1, out / width) }, kids)
  end
  local w = sliding and not vertical and GLYPH + out or nil -- nil: as wide as it needs
  barWidget.render(lane({ gap = GAP, align = "center", clip = true, width = w, minWidth = w }, all))
end

-- One step of the slide, then sleeps until the next: a frame, or the end of the name or
-- the pop. It also slides to a new width, as when the battery replaces the name.
local function step(changed)
  local left = popUntil - noctalia.nowMs()
  local nameLeft = shown and left - (POP_MS - NAME_MS) or 0 -- hovering shows the battery
  if naming ~= (nameLeft > 0) then
    naming = not naming
    changed = true
  end
  local kids, width = content()
  local target = (hovered or left > 0) and width or 0
  if out ~= target then
    changed = true
    out += (target - out) * EASE
    if math.abs(target - out) < 1 then
      out = target
    end
  end
  if changed then
    draw(kids, width, out ~= target)
  end
  noctalia.setUpdateInterval(out ~= target and FRAME_MS or naming and nameLeft or left > 0 and left or IDLE_MS)
end

function update()
  step(false)
end

function onHover(entered)
  hovered = entered
  if entered then
    shown = nil
  end
  step(entered)
end

local function set(value, first)
  bt = value or { devices = {} }
  local now, before, rows = noctalia.nowMs(), connected, {}
  if value then -- nil while watch.py restarts
    connected = {}
  end
  for _, d in ipairs(bt.devices) do
    connected[d.id] = true
    devices.addRows(rows, d)
    local dozed = string.find(d.type, "^input%-") and now - (goneMs[d.id] or -AWAY_MS) < AWAY_MS
    if not (first or before[d.id] or dozed) then
      if out == 0 and now >= popUntil then
        shown = {}
      end
      if shown then
        shown[d.id] = true
      end
      popUntil = now + POP_MS
    end
  end
  for id in pairs(before) do
    if not connected[id] then
      goneMs[id] = now
      noctalia.state.set("bluetooth_gone", goneMs)
    end
  end
  if #rows > 0 then
    barWidget.setTooltip(rows)
  else
    barWidget.clearTooltip()
  end
  step(true)
end

noctalia.state.watch("bluetooth", set)
-- Devices that were already there when this script starts don't pop.
set(noctalia.state.get("bluetooth"), true)
