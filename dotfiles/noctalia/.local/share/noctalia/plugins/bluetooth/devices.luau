--!nonstrict
-- How a device from watch.py is shown: its icon, its main level and its tooltip rows.
--
-- Part of the dotfiles, under the repo's GPL-3.0 license (LICENSE at the repo root).

local M = {}

-- By BlueZ's icon name (watch.py's "type").
local GLYPHS = {
  airpods = "device-airpods",
  ["audio-card"] = "device-speaker",
  ["audio-headphones"] = "headphones",
  ["audio-headset"] = "headset",
  ["audio-speakers"] = "device-speaker",
  ["camera-photo"] = "camera",
  ["camera-video"] = "camera",
  computer = "device-laptop",
  ["input-gaming"] = "device-gamepad",
  ["input-keyboard"] = "keyboard",
  ["input-mouse"] = "mouse",
  ["input-tablet"] = "pencil",
  phone = "device-mobile",
  printer = "printer",
  ["video-display"] = "device-tv",
}

function M.glyph(d)
  if d.type == "airpods" and d.battery.single then
    return "headphones" -- AirPods Max
  end
  return GLYPHS[d.type] or "bluetooth"
end

function M.percent(part)
  return string.format("%d%%", part[1])
end

-- [level, charging], or nil if unknown. Of two pods the lower, as it runs out first.
function M.main(d)
  local l, r = d.battery.left, d.battery.right
  return d.battery.single or (l and r and r[1] < l[1] and r) or l or r
end

function M.addRows(rows, d)
  local function add(key, part)
    local value = M.percent(part) .. (part[2] and " " .. noctalia.tr("ui.charging") or "")
    table.insert(rows, { key = key, value = value })
  end
  if d.battery.single then
    add(d.name, d.battery.single)
    return
  end
  table.insert(rows, { key = d.name, value = noctalia.tr("ui.connected") })
  for _, k in ipairs({ "left", "right", "case" }) do
    if d.battery[k] then
      add(noctalia.tr("ui." .. k), d.battery[k])
    end
  end
end

return M
