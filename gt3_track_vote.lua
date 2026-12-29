-- GT3 track vote for AssettoServer's VotingPresetPlugin (CSP online script).
-- Reads the vote from server chat and sends /vt <number> just before the vote ends.
-- You can change your pick until then. Long lists scroll with the mouse wheel.
-- The number of maps is set on the server: VoteChoices in plugin_voting_preset_cfg.yml

local VOTE_DURATION = 100 -- same as VotingDurationSeconds in plugin_voting_preset_cfg.yml
local SERVER_NAME = "" -- line above the title. Empty uses the real server name, or type your own text here
local MAX_ROWS = 8 -- rows on screen at once, two maps per row
local SORT_BY_NAME = true -- A to Z, with "Stay on current track" first

-- zip with the two fonts: Michroma (wide racing letters) and Barlow (small text)
local ASSETS_ZIP = "https://raw.githubusercontent.com/assettotooking/DriftDelinquents/main/gt3_vote_assets.zip"

-- values can be overridden in csp_extra_options.ini (red, green, blue, opacity: 0 to 1)
local config = ac.configValues({
  ACCENT_COLOR = rgbm(0.84, 0, 0.11, 1),       -- racing red
  PANEL_COLOR = rgbm(0.045, 0.05, 0.06, 0.94), -- dark background
})

local WHITE, GREY = rgbm(1, 1, 1, 1), rgbm(0.68, 0.7, 0.74, 1)
local ROW, ROW_HOVER = rgbm(0.13, 0.14, 0.16, 1), rgbm(0.24, 0.25, 0.28, 1)
local LAMP_OFF, SHADE = rgbm(0.2, 0.21, 0.23, 1), rgbm(0, 0, 0, 0.35)

local wide, plain = "Arial", "Arial" -- until the zip has downloaded
web.loadRemoteAssets(ASSETS_ZIP, function(err, folder)
  if err or not folder then
    ac.warn("[GT3Vote] asset download failed: " .. tostring(err))
    return
  end
  wide = "Michroma:" .. folder
  plain = "Barlow:" .. folder .. ";Weight=Bold"
end)

---------------------------------------------------------------------
-- The vote
---------------------------------------------------------------------
local SEND_AT = 1 -- seconds left when your pick is sent
local options, timeLeft, voted, open, sent, scroll = {}, 0, nil, false, false, 0

local function reset()
  options, timeLeft, voted, open, sent, scroll = {}, 0, nil, false, false, 0
end

local function byName(a, b)
  local stayA = a.name:find("Stay on current track", 1, true) ~= nil
  local stayB = b.name:find("Stay on current track", 1, true) ~= nil
  if stayA ~= stayB then return stayA end
  local nameA, nameB = a.name:lower(), b.name:lower()
  if nameA ~= nameB then return nameA < nameB end
  return a.id < b.id
end

ac.onChatMessage(function(message, senderCarIndex)
  if senderCarIndex ~= -1 then return false end -- server messages only

  if message:find("Vote for next track", 1, true) then
    reset()
    timeLeft = VOTE_DURATION
  elseif message:find("Track vote ended", 1, true) then
    reset()
  else
    local id, name = message:match("^%s*/vt (%d+) %- (.+)$")
    if id and timeLeft > 0 then
      table.insert(options, { id = tonumber(id), name = (name:gsub("%.%s*$", "")) })
      if SORT_BY_NAME then table.sort(options, byName) end
    end
  end
  return false -- keep the message visible in chat
end)

local frameTime, clockTime = 0, 0

function script.update(dt)
  frameTime, clockTime = dt, clockTime + dt
  if timeLeft > 0 then
    timeLeft = timeLeft - dt
    if voted ~= nil and not sent and timeLeft <= SEND_AT then
      sent = true
      ac.sendChatMessage("/vt " .. voted)
    end
    if timeLeft <= 0 then reset() end
  end
end

-- the name from the server's config, without the "ℹ8081" port tag AssettoServer adds
local shownName = SERVER_NAME
local function serverName()
  if shownName == "" then
    local ok, name = pcall(ac.getServerName)
    if ok and type(name) == "string" then
      shownName = name:gsub("%s*ℹ%d*.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    end
  end
  return shownName
end

local function pickedName()
  for _, o in ipairs(options) do if o.id == voted then return o.name end end
end

---------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------
local glow = {} -- per button: 0 is normal, 1 is fully hovered

local function mix(a, b, k)
  return rgbm(a.r + (b.r - a.r) * k, a.g + (b.g - a.g) * k, a.b + (b.b - a.b) * k, a.mult + (b.mult - a.mult) * k)
end

-- text centred on y. align: 0 left, 0.5 centre, 1 right. Shrinks to fit maxWidth.
local function text(font, str, size, x, y, align, maxWidth, color)
  ui.pushDWriteFont(font)
  local m = ui.measureDWriteText(str, size)
  if m.x > maxWidth then
    size = size * maxWidth / m.x
    m = ui.measureDWriteText(str, size)
  end
  ui.dwriteDrawText(str, size, vec2(x - m.x * align, y - m.y / 2), color)
  ui.popDWriteFont()
end

-- capitals, including accented letters that Lua's own upper() skips
local ACCENTS = { ["ä"]="Ä", ["ö"]="Ö", ["ü"]="Ü", ["é"]="É", ["è"]="È", ["ê"]="Ê", ["á"]="Á", ["à"]="À", ["ã"]="Ã",
  ["ó"]="Ó", ["ô"]="Ô", ["í"]="Í", ["ú"]="Ú", ["ñ"]="Ñ", ["ç"]="Ç" }
local function capitals(str)
  for small, big in pairs(ACCENTS) do str = str:gsub(small, big) end
  return str:upper()
end

-- a box leaning forward by "lean" pixels at the top
local function slanted(x, y, w, h, lean, color)
  ui.pathLineTo(vec2(x + lean, y))
  ui.pathLineTo(vec2(x + w + lean, y))
  ui.pathLineTo(vec2(x + w, y + h))
  ui.pathLineTo(vec2(x, y + h))
  ui.pathFillConvex(color)
end

-- chequered flag strip, leaning like the box next to it
local function chequers(x, y, cell, cols, rows, lean)
  for r = 0, rows - 1 do
    for c = 0, cols - 1 do
      local shift = lean * (rows - 1 - r) / rows
      slanted(x + c * cell + shift, y + r * cell, cell, cell, lean / rows, (r + c) % 2 == 0 and WHITE or rgbm(0.02, 0.02, 0.02, 1))
    end
  end
end

-- five start lights: one more comes on with every fifth of the vote
local function lights(x, y, radius, gap)
  local on = math.floor((1 - timeLeft / VOTE_DURATION) * 5 + 0.0001) + 1
  if timeLeft <= 5 then on = math.floor(clockTime * 4) % 2 == 0 and 5 or 0 end
  for i = 1, 5 do
    local at = vec2(x + (i - 1) * gap, y)
    ui.drawCircleFilled(at, radius + 3, rgbm(0, 0, 0, 1), 24)
    ui.drawCircleFilled(at, radius, i <= on and config.ACCENT_COLOR or LAMP_OFF, 24)
  end
end

-- invisible click area. Returns clicked, and how much it is hovered (0 to 1).
local function area(id, x, y, w, h)
  ui.setCursor(vec2(x, y))
  local clicked = ui.invisibleButton(id, vec2(w, h))
  local k = (glow[id] or 0) + (ui.itemHovered() and frameTime or -frameTime) * 8
  glow[id] = math.max(0, math.min(1, k))
  return clicked, glow[id]
end

local function clockText()
  return string.format("%d:%02d", math.floor(timeLeft / 60), math.floor(timeLeft % 60))
end

-- the button at the top of the screen
local function drawButton(screen)
  local s = math.min(1, screen.x * 0.9 / 520)
  local w, h = 520 * s, 100 * s
  ui.transparentWindow("gt3VoteButton", vec2((screen.x - w) / 2, 30), vec2(w, h), true, true, function()
    local clicked, k = area("openVote", 0, 0, w, 84 * s)
    local lean, y, bh = 22 * s, 4 * s, 72 * s
    slanted(6 * s, y + 5 * s, 482 * s, bh, lean, SHADE)
    slanted(0, y, 340 * s, bh, lean, mix(config.PANEL_COLOR, ROW_HOVER, k))
    slanted(340 * s, y, 142 * s, bh, lean, mix(config.ACCENT_COLOR, WHITE, k * 0.15))
    chequers(0, y, 18 * s, 2, 4, lean)

    local pick = pickedName()
    text(wide, "TRACK VOTE", 25 * s, 66 * s, y + 25 * s, 0, 270 * s, WHITE)
    text(plain, pick and "Your pick: " .. pick or "Click to choose the next track", 17 * s,
      60 * s, y + 54 * s, 0, 268 * s, mix(GREY, WHITE, k))
    text(wide, clockText(), 28 * s, 421 * s, y + bh / 2, 0.5, 120 * s, WHITE)

    -- time left
    slanted(0, y + bh + 4 * s, 482 * s, 5 * s, 1.5 * s, SHADE)
    slanted(0, y + bh + 4 * s, 482 * s * math.max(0, timeLeft / VOTE_DURATION), 5 * s, 1.5 * s, config.ACCENT_COLOR)
    if clicked then open = true end
  end)
end

local function drawTrack(o, x, y, w, h, s)
  local picked = voted == o.id
  local clicked, k = false, 0
  if not sent then clicked, k = area("vote" .. o.id, x, y, w, h) end

  local lean = 12 * s
  slanted(x, y, w - lean, h, lean, picked and config.ACCENT_COLOR or mix(ROW, ROW_HOVER, k))
  slanted(x, y, (5 + 5 * k) * s, h, lean, picked and WHITE or config.ACCENT_COLOR)
  text(wide, capitals(o.name), 18 * s, x + (28 + 6 * k) * s, y + h / 2, 0, w - (picked and 130 or 58) * s, WHITE)
  if picked then text(plain, "YOUR PICK", 15 * s, x + w - 24 * s, y + h / 2, 1, 90 * s, WHITE) end
  if clicked then voted = o.id end
end

local WIDTH, HEAD, FOOT, STEP = 980, 128, 70, 58

local function drawList(screen)
  local cols = #options > 5 and 2 or 1
  local rows = math.ceil(#options / cols)
  local shown = math.min(rows, MAX_ROWS)
  local maxScroll = rows - shown
  local fullW, fullH = cols == 2 and WIDTH or 700, HEAD + shown * STEP + FOOT
  local s = math.min(1, screen.x * 0.95 / fullW, screen.y * 0.92 / fullH) -- smaller on small screens
  local w, h = fullW * s, fullH * s

  ui.transparentWindow("gt3VoteList", vec2((screen.x - w) / 2, (screen.y - h) / 2), vec2(w, h), true, true, function()
    ui.drawRectFilled(vec2(0, 0), vec2(w, h), config.PANEL_COLOR)
    ui.drawRectFilled(vec2(0, 0), vec2(w, 5 * s), config.ACCENT_COLOR)

    -- header
    chequers(28 * s, 34 * s, 16 * s, 2, 4, 18 * s)
    local name = serverName()
    if name ~= "" then
      text(plain, name, 18 * s, 92 * s, 41 * s, 0, w - (cols == 2 and 500 or 290) * s, GREY)
      text(wide, "NEXT TRACK", 34 * s, 90 * s, 77 * s, 0, 330 * s, WHITE)
    else
      text(wide, "NEXT TRACK", 34 * s, 90 * s, 66 * s, 0, 330 * s, WHITE)
    end
    if cols == 2 then lights(w - 372 * s, 66 * s, 13 * s, 36 * s) end
    slanted(w - 178 * s, 36 * s, 136 * s, 60 * s, 16 * s, config.ACCENT_COLOR)
    text(wide, clockText(), 27 * s, w - 102 * s, 66 * s, 0.5, 116 * s, WHITE)

    -- tracks
    if maxScroll > 0 and ui.windowHovered() then scroll = scroll - ui.mouseWheel() end
    scroll = math.max(0, math.min(maxScroll, scroll))
    local first = math.floor(scroll + 0.5)
    local left, gap = 28 * s, 12 * s
    local space = w - 2 * left - (maxScroll > 0 and 12 * s or 0) -- room for the scroll bar
    local colW = (space - (cols - 1) * gap) / cols
    local last = math.min(#options, (first + shown) * cols)
    for i = first * cols + 1, last do
      local row, col = math.floor((i - 1) / cols) - first, (i - 1) % cols
      drawTrack(options[i], left + col * (colW + gap), (HEAD + row * STEP) * s, colW, (STEP - 10) * s, s)
    end
    if maxScroll > 0 then
      local top, height = HEAD * s, (shown * STEP - 10) * s
      local barH = height * shown / rows
      local barY = top + (height - barH) * first / maxScroll
      ui.drawRectFilled(vec2(w - 24 * s, top), vec2(w - 19 * s, top + height), ROW)
      ui.drawRectFilled(vec2(w - 24 * s, barY), vec2(w - 19 * s, barY + barH), config.ACCENT_COLOR)
    end

    -- footer
    local footY = (HEAD + shown * STEP + 28) * s
    local note = "Pick a track"
    if sent then note = "Vote sent"
    elseif voted ~= nil then note = "Sends at 0:01, you can still change" end
    text(plain, note, 18 * s, 30 * s, footY, 0, w * 0.4, voted ~= nil and WHITE or GREY)
    if maxScroll > 0 then
      local clicked, k = area("moreTracks", w - 440 * s, footY - 21 * s, 250 * s, 42 * s)
      text(plain, string.format("Scroll or click for more   %d-%d of %d", first * cols + 1, last, #options),
        17 * s, w - 315 * s, footY, 0.5, 245 * s, mix(GREY, WHITE, k))
      if clicked then scroll = first >= maxScroll and 0 or math.min(maxScroll, first + shown) end
    end
    local clicked, k = area("closeVote", w - 170 * s, footY - 21 * s, 142 * s, 42 * s)
    slanted(w - 170 * s, footY - 21 * s, 130 * s, 42 * s, 12 * s, mix(ROW, ROW_HOVER, k))
    text(wide, "CLOSE", 16 * s, w - 99 * s, footY, 0.5, 100 * s, WHITE)
    if clicked then open = false end
  end)
end

function script.drawUI()
  if #options == 0 or timeLeft <= 0 then return end
  local screen = ac.getUI().windowSize
  if open then drawList(screen) else drawButton(screen) end
end
