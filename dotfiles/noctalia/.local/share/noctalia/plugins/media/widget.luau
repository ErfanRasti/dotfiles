--!nonstrict
-- The playing song: its round cover, turning (rotate_cover) with three bars bouncing on it
-- (show_bars) while it plays and still while paused. The title slides out on hover; the
-- tooltip has it in full. Hidden while no player is open.
--
-- Part of the dotfiles, under the repo's GPL-3.0 license (LICENSE at the repo root).

local ART = 16
local GAP = 4
local TITLE_WIDTH = 220 -- longer titles are cut
local ADVANCE = 9 -- a character's width, at least: it only times the slide
local BAR = 8 -- a bar's full height
local SPEEDS = { 0.007, 0.0095, 0.0055 } -- radians per ms, one per bar
local TURN = 0.036 -- degrees per ms of the song: a turn every 10 s
-- Part of the way left that each frame slides; all of it with animations off.
local EASE = noctalia.getSetting("shell.animation.enabled") ~= false and 0.25 or 1
-- Between updates: sliding, playing (frame_ms), else a poll, as plugins aren't told when a
-- song starts.
local SLIDE_MS = 16
local PLAY_MS = noctalia.getConfig("frame_ms")
local POLL_MS = 1000

local COVERS = noctalia.pluginDataDir()
local SHOW_BARS = noctalia.getConfig("show_bars")
local ROTATE = noctalia.getConfig("rotate_cover")

local hovered = false
local out = 0 -- how far the title is out, 0..1
local interval = nil
local coverUrl = nil
local cover = nil
local tooltip = nil
local drawn = nil -- what the last draw showed, to skip drawing the same again

local function loadCover(url)
  if url == coverUrl then
    return
  end
  coverUrl = url
  cover = nil
  local path = string.match(url, "^file://(.*)")
  if path then
    cover = string.gsub(path, "%%(%x%x)", function(hex)
      return string.char(tonumber(hex, 16))
    end)
  elseif string.find(url, "^https?://") then
    local name = string.sub(string.gsub(url, "%W", "_"), -80)
    path = COVERS .. "/" .. name
    if noctalia.fileExists(path) then
      cover = path
      return
    end
    for _, old in ipairs(noctalia.listDir(COVERS)) do
      if old ~= name .. ".part" then -- being downloaded, by another bar or before a reload
        noctalia.removeFile(COVERS .. "/" .. old)
      end
    end
    noctalia.download(url, path, function(ok)
      if ok and url == coverUrl then
        cover = path
      end
    end)
  end
end

local function draw(title, playing, angle)
  local art = {
    cover and ui.image({ path = cover, width = ART, height = ART, radius = ART / 2, fit = "cover",
      rotation = ROTATE and angle or 0 })
      or ui.box({ width = ART, height = ART, radius = ART / 2, fill = "surface_variant" }),
  }
  if SHOW_BARS then
    local now = noctalia.nowMs()
    local bars = {}
    for i, speed in ipairs(SPEEDS) do
      bars[i] = ui.box({ width = 2, height = BAR, radius = 1, fill = "tertiary",
        scaleY = playing and 0.6 + 0.4 * math.sin(now * speed + i * 2) or 0.25 })
    end
    -- Laid out after the cover and painted back over it.
    art[2] = ui.row({ width = ART, minWidth = ART, height = ART, radius = ART / 2, fill = "#00000080",
      gap = 1, align = "center", justify = "center", translateX = -ART }, bars)
  end
  local kids = { ui.row({ width = ART, minWidth = ART, height = ART, clip = true, align = "center" }, art) }
  local w = nil -- nil: as wide as it needs
  if out > 0 then
    kids[2] = ui.label({ text = title, maxLines = 1, maxWidth = TITLE_WIDTH, opacity = out })
    if out < 1 then
      w = ART + out * (GAP + math.min(TITLE_WIDTH, (utf8.len(title) or #title) * ADVANCE))
    end
  end
  barWidget.render(ui.row({ gap = GAP, align = "center", clip = true, width = w, minWidth = w }, kids))
end

function update()
  local player = noctalia.mediaPlayer()
  local next = POLL_MS
  barWidget.setVisible(player ~= nil)
  if player then
    local playing = player.status == "Playing"
    local moving = playing and (SHOW_BARS or ROTATE and cover)
    local title = table.concat({ player.title, table.unpack(player.artists) }, " - ")
    local target = hovered and not barWidget.isVertical() and 1 or 0
    loadCover(player.artUrl)
    out += (target - out) * EASE
    if math.abs(target - out) < 0.02 then
      out = target
    end
    local key = title .. out .. tostring(cover)
    if moving or key ~= drawn then
      draw(title, playing, player.positionMs * TURN % 360)
    end
    if title ~= tooltip then
      tooltip = title
      barWidget.setTooltip(title)
    end
    drawn = not moving and key or nil
    next = out ~= target and SLIDE_MS or moving and PLAY_MS or POLL_MS
  end
  if next ~= interval then
    interval = next
    noctalia.setUpdateInterval(next)
  end
end

function onHover(entered)
  hovered = entered
  update()
end

update()
