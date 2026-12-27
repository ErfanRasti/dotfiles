--!nonstrict
-- Privacy indicators, mac style: a little filled circle per thing in use, in its
-- colour, with the glyph in the matching "on" tone (on_green on green, ...).
--
--   (screen-share) (camera) (microphone) (volume) (map-pin)
--        red         green      orange     purple    blue
--
-- probe.sh reports what is in use (and by which apps); it runs every second, one
-- at a time, and the bar redraws only when the answer or the colours change.
-- Hidden while nothing is in use (hide_inactive), so the capsule group around it
-- shrinks back to the volume widgets, as with noctalia's own privacy widget.
--
-- When an app starts using one, its dot briefly widens to name it, then shrinks
-- back: a browser by its tab (cut to the site, from its window title when it
-- started), anything else by its own name. The tooltip keeps the names. The name slides out of the dot and back
-- in: the pill's clipped width is stepped frame by frame (the plugin UI has no
-- transitions), at ~60 fps only while sliding.
--
-- Part of the dotfiles, under the repo's GPL-3.0 license (LICENSE at the repo root).

local POLL_MS = 1000
-- A page asking once ("where am I") holds GeoClue only for a moment, which a poll
-- can miss or flash for a single frame: location stays lit this long after it was
-- last seen in use.
local LOCATION_HOLD_MS = 3000
-- How long a dot names a new app or tab (slides included), how long it slides
-- open and shut, and how wide (logical px) the name may get before it is cut. The
-- bar font is monospace: LABEL_ADVANCE px a character.
local LABEL_MS = 3500
local ANIMATE = noctalia.getSetting("shell.animation.enabled") ~= false
local LABEL_IN_MS = ANIMATE and 280 or 0
local LABEL_OUT_MS = ANIMATE and 320 or 0
local LABEL_WIDTH = 120
local LABEL_FONT = 11
local LABEL_ADVANCE = LABEL_FONT * 0.6
local LABEL_GAP = 4
local FRAME_MS = 16
local COLORS = "~/.cache/noctalia/privacy-colors.json" -- the privacy_colors template
local PROBE = noctalia.pluginDir() .. "/probe.sh"
-- Circle diameter and glyph size in logical px; fits the 28px bar's capsule.
local DOT = 18
local GLYPH = 12
-- With hide_inactive off, idle indicators are faint circles.
local INACTIVE_FILL = "outline_variant/0.5"
local INACTIVE_INK = "on_surface_variant"

-- Order on the bar; `fallback` is the palette role used when a custom colour name
-- can't be resolved (the template hasn't run yet).
local KINDS = {
  { key = "screen", glyph = "screen-share", fallback = "error" },
  { key = "camera", glyph = "camera", fallback = "tertiary" },
  { key = "mic", glyph = "microphone", fallback = "secondary" },
  { key = "audio", glyph = "volume", fallback = "tertiary" }, -- recording what plays
  { key = "location", glyph = "map-pin", fallback = "primary" },
}

local palette = {}
local paletteMtime = -1
local state = { screen = {}, camera = {}, mic = {}, audio = {}, location = {} }
local busy = false
local locationSeenMs = nil
local locationApps = {}
-- Per kind, the apps already named while it stays in use (app -> name shown), so
-- each pops once. A browser's name is its tab as it was when it started: a window's
-- title follows whatever tab is active, so it's read once.
local named = { screen = {}, camera = {}, mic = {}, audio = {}, location = {} }
-- Per kind, the name its dot is showing: { text, width, startMs, from }. `from` is how far
-- it was already out when it started, so a new name slides on from there.
local pops = {}
local lastProbeMs = nil
local drawnKey = nil

local function loadPalette()
  local info = noctalia.fileInfo(COLORS)
  local mtime = info and info.mtime or -2
  if mtime == paletteMtime then
    return false
  end
  paletteMtime = mtime
  local raw = info and noctalia.readFile(COLORS)
  local data = raw and noctalia.json.decode(raw)
  palette = type(data) == "table" and data or {}
  return true
end

-- The circle's fill and its glyph's ink: a custom colour from the template with its
-- on_ tone, a palette role with its on_ role, or #RRGGBB with black or white.
local CUSTOM = {
  red = true, orange = true, yellow = true, green = true, mint = true, teal = true,
  cyan = true, blue = true, indigo = true, purple = true, pink = true, brown = true,
}

local function contrast(hex)
  local r, g, b = hex:match("^#(%x%x)(%x%x)(%x%x)")
  if not r then
    return "on_surface"
  end
  local y = 0.299 * tonumber(r, 16) + 0.587 * tonumber(g, 16) + 0.114 * tonumber(b, 16)
  return y > 150 and "#000000" or "#ffffff"
end

local function colorsFor(kind)
  local want = string.lower(noctalia.getConfig(kind.key .. "_color") or "")
  if palette[want] then
    return palette[want], palette["on_" .. want] or contrast(palette[want])
  end
  if want == "" or CUSTOM[want] then
    want = kind.fallback
  end
  if string.sub(want, 1, 1) == "#" then
    return want, contrast(want)
  end
  return want, "on_" .. want
end

local function tooltip()
  local lines = {}
  for _, kind in ipairs(KINDS) do
    local apps = state[kind.key]
    if #apps > 0 then
      local names = {}
      for i, a in ipairs(apps) do
        local tab = named[kind.key][a]
        names[i] = tab and tab ~= a and (a .. " (" .. tab .. ")") or a
      end
      table.insert(lines, noctalia.tr("ui." .. kind.key) .. ": " .. table.concat(names, ", "))
    end
  end
  return #lines > 0 and table.concat(lines, "\n") or noctalia.tr("ui.idle")
end

-- How much wider than the round dot a pill is with its name out: gap, name, and a right
-- edge as wide as the dot's own padding.
local function pillExtra(pop)
  return LABEL_GAP + pop.width + (DOT - GLYPH) / 2
end

-- How far a kind's name is out, 0..1 (eased; above 1 while it shrinks from a longer name),
-- or nil once it's back in.
local function progress(key, now)
  local pop = pops[key]
  if not pop then
    return nil
  end
  local t = now - pop.startMs
  if t >= LABEL_MS then
    pops[key] = nil
    return nil
  end
  if t < LABEL_IN_MS then
    local x = 1 - t / LABEL_IN_MS
    return pop.from + (1 - pop.from) * (1 - x * x * x) -- ease-out cubic
  end
  local left = LABEL_MS - t
  if left < LABEL_OUT_MS then
    local x = left / LABEL_OUT_MS
    return x * x * (3 - 2 * x) -- smoothstep
  end
  return 1
end

-- Redraws only when what's shown changes: the key is built first, the tree after.
local function draw()
  local hide = noctalia.getConfig("hide_inactive")
  local gap = noctalia.getConfig("gap") or 4
  local vertical = barWidget.isVertical()
  local now = noctalia.nowMs()
  local shown, parts = {}, {}
  for _, kind in ipairs(KINDS) do
    local on = #state[kind.key] > 0
    if on or not hide then
      local fill, ink = INACTIVE_FILL, INACTIVE_INK
      local p = on and not vertical and progress(kind.key, now)
      local pop = p and pops[kind.key]
      local extra = pop and math.floor(p * pillExtra(pop) + 0.5) or 0
      if on then
        fill, ink = colorsFor(kind)
      end
      table.insert(shown, { kind, fill, ink, pop, p, extra })
      table.insert(parts, kind.key .. "=" .. fill .. "/" .. ink .. "@" .. extra .. (pop and pop.text or ""))
    end
  end
  local tip = tooltip()
  local key = table.concat(parts, ",") .. "|" .. tip .. "|" .. gap .. "|" .. tostring(vertical)
  if key == drawnKey then
    return
  end
  drawnKey = key

  if #shown == 0 then
    barWidget.setVisible(false)
    return
  end
  local dots = {}
  for i, s in ipairs(shown) do
    -- A round dot; while it names an app or tab, a pill as wide as the slide has
    -- got, the glyph then the name in the same ink, clipped to it.
    local kids = { ui.glyph({ name = s[1].glyph, size = GLYPH, color = s[3] }) }
    local pop = s[4]
    if pop then
      kids[2] = ui.label({ text = pop.text, fontSize = LABEL_FONT, fontWeight = "semibold", color = s[3],
        opacity = math.min(1, s[5]), maxLines = 1, minWidth = pop.width, maxWidth = pop.width })
    end
    local w = DOT + s[6]
    dots[i] = ui.row({
      key = s[1].key, width = w, minWidth = w, maxWidth = w, height = DOT, minHeight = DOT,
      radius = DOT / 2, fill = s[2], align = "center", gap = LABEL_GAP, clip = true,
      paddingH = (DOT - GLYPH) / 2,
    }, kids)
  end
  barWidget.render((vertical and ui.column or ui.row)({ gap = gap, align = "center", tooltip = tip }, dots))
  barWidget.setVisible(true)
end

local function probe()
  if busy then
    return
  end
  busy = true
  noctalia.runAsync({
    PROBE,
    noctalia.getSetting("shell.privacy.mic_filter_regex") or "",
    noctalia.getSetting("shell.privacy.cam_filter_regex") or "",
    noctalia.getSetting("shell.privacy.screen_filter_regex") or "",
  }, function(result)
    busy = false
    local data = result.exitCode == 0 and noctalia.json.decode(result.stdout or "")
    if type(data) == "table" then
      local now = noctalia.nowMs()
      local loc = data.location or {}
      -- kind -> app -> tab, under the names the dots use
      local tabs = type(data.tabs) == "table" and data.tabs or {}
      local raw = tabs.location or {}
      tabs.location = {}
      if #loc > 0 then
        locationSeenMs = now
        locationApps = {}
        for i, id in ipairs(loc) do
          local app = (string.gsub(id, "^%l", string.upper)) -- bare DesktopIds ("chromium")
          locationApps[i] = app
          tabs.location[app] = raw[id]
        end
      end
      state = {
        screen = data.screen or {},
        camera = data.camera or {},
        mic = data.mic or {},
        audio = data.audio or {},
        location = (locationSeenMs and now - locationSeenMs < LOCATION_HOLD_MS) and locationApps or {},
      }
      -- Name each app the first time it shows up while its kind stays in use; a kind
      -- going idle forgets them, so the next use names them afresh.
      for _, kind in ipairs(KINDS) do
        local k = kind.key
        local seen, fresh = named[k], {}
        if #state[k] == 0 then
          named[k] = {}
        end
        for _, app in ipairs(state[k]) do
          if not seen[app] then
            local tab = tabs[k] and tabs[k][app]
            seen[app] = type(tab) == "string" and tab or app
            table.insert(fresh, seen[app])
          end
        end
        if #fresh > 0 then
          local text = table.concat(fresh, ", ")
          local pop = { text = text, startMs = now, from = 0,
            width = math.min(LABEL_WIDTH, math.ceil((utf8.len(text) or #text) * LABEL_ADVANCE)) }
          local shown = progress(k, now)
          if shown then
            pop.from = shown * pillExtra(pops[k]) / pillExtra(pop)
          end
          pops[k] = pop
          noctalia.setUpdateInterval(FRAME_MS) -- slide from the next frame, not the next poll
        end
      end
    end
    draw()
  end)
end

-- Ticks every FRAME_MS while a name slides, else every POLL_MS; a new interval
-- only starts after the next tick, so frames resume two polls before a slide back
-- in. The probe runs about once a POLL_MS.
function update()
  local now = noctalia.nowMs()
  local animating, idle = false, true
  for key, pop in pairs(pops) do
    local p = progress(key, now)
    if p then
      animating = true
      idle = idle and p == 1 and pop.startMs + LABEL_MS - LABEL_OUT_MS - now > 2 * POLL_MS
    end
  end
  noctalia.setUpdateInterval(idle and POLL_MS or FRAME_MS)
  if not lastProbeMs or now - lastProbeMs >= POLL_MS - FRAME_MS then
    lastProbeMs = now
    if loadPalette() then
      drawnKey = nil
    end
    probe()
  end
  if animating then
    draw()
  end
end

function onConfigChanged()
  drawnKey = nil
  draw()
end

loadPalette()
draw()
