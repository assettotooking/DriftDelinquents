-- GT3 track vote for AssettoServer's VotingPresetPlugin (CSP online script).
-- Reads the vote from server chat and sends /vt <number> just before the vote ends.
-- You can change your pick until then. Long lists scroll with the mouse wheel.
-- The number of maps is set on the server: VoteChoices in plugin_voting_preset_cfg.yml

local VOTE_DURATION = 300 -- same as VotingDurationSeconds in plugin_voting_preset_cfg.yml
local SERVER_NAME = "" -- line above the title. Empty uses the real server name, or type your own text here
local SIZE = 0.8 -- size of the button and the list: 1 is bigger, 0.6 is small
local TOP = 0.2 -- how far down the right side the button sits: 0 is the top, 0.5 is halfway
local MAX_ROWS = 8 -- rows on screen at once, two maps next to each other. Longer lists scroll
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

-- the button, against the right edge of the screen
local function drawButton(screen)
  local s = math.min(SIZE, screen.x * 0.9 / 400)
  local w, h = 400 * s, 84 * s
  local top = math.max(0, math.min(screen.y - h, screen.y * TOP))
  ui.transparentWindow("gt3VoteButton", vec2(screen.x - w, top), vec2(w, h), true, true, function()
    local clicked, k = area("openVote", 0, 0, w, h)
    local lean, y, bh = 20 * s, 2 * s, 68 * s
    slanted(0, y, 272 * s, bh, lean, mix(config.PANEL_COLOR, ROW_HOVER, k))
    slanted(272 * s, y, 160 * s, bh, lean, mix(config.ACCENT_COLOR, WHITE, k * 0.15)) -- runs off the screen edge
    chequers(0, y, 17 * s, 2, 4, lean)

    local pick = pickedName()
    text(wide, "TRACK VOTE", 21 * s, 62 * s, y + 23 * s, 0, 208 * s, WHITE)
    text(plain, pick and "Your pick: " .. pick or "Click to choose", 17 * s,
      56 * s, y + 50 * s, 0, 206 * s, mix(GREY, WHITE, k))
    text(wide, clockText(), 25 * s, 342 * s, y + bh / 2, 0.5, 96 * s, WHITE)

    -- time left
    slanted(0, y + bh + 4 * s, 410 * s, 5 * s, 1.5 * s, SHADE)
    slanted(0, y + bh + 4 * s, 400 * s * math.max(0, timeLeft / VOTE_DURATION), 5 * s, 1.5 * s, config.ACCENT_COLOR)
    if clicked then open = true end
  end)
end

local function drawTrack(o, x, y, w, h, s)
  local picked = voted == o.id
  local clicked, k = false, 0
  if not sent then clicked, k = area("vote" .. o.id, x, y, w, h) end

  local lean = 10 * s
  slanted(x, y, w - lean, h, lean, picked and config.ACCENT_COLOR or mix(ROW, ROW_HOVER, k))
  slanted(x, y, (5 + 5 * k) * s, h, lean, picked and WHITE or config.ACCENT_COLOR)
  text(wide, capitals(o.name), 17 * s, x + (26 + 6 * k) * s, y + h / 2, 0, w - (picked and 122 or 50) * s, WHITE)
  if picked then text(plain, "YOUR PICK", 15 * s, x + w - 20 * s, y + h / 2, 1, 80 * s, WHITE) end
  if clicked then voted = o.id end
end

local HEAD, FOOT, STEP = 148, 58, 46

-- the list in the middle of the screen: two columns, or one with 5 maps or fewer
local function drawList(screen)
  local cols = #options > 5 and 2 or 1
  local rows = math.ceil(#options / cols)
  local shown = math.min(rows, MAX_ROWS)
  local maxScroll = rows - shown
  local fullW = cols == 2 and 860 or 470
  local fullH = HEAD + shown * STEP + FOOT
  local s = math.min(SIZE, screen.x * 0.95 / fullW, screen.y * 0.94 / fullH) -- smaller on small screens
  local w, h = fullW * s, fullH * s

  ui.transparentWindow("gt3VoteList", vec2((screen.x - w) / 2, (screen.y - h) / 2), vec2(w, h), true, true, function()
    ui.drawRectFilled(vec2(0, 0), vec2(w, h), config.PANEL_COLOR)
    ui.drawRectFilled(vec2(0, 0), vec2(w, 5 * s), config.ACCENT_COLOR)

    -- header
    chequers(24 * s, 24 * s, 14 * s, 2, 4, 16 * s)
    local name = serverName()
    if name ~= "" then
      text(plain, name, 17 * s, 80 * s, 31 * s, 0, w - 240 * s, GREY)
      text(wide, "NEXT TRACK", 25 * s, 78 * s, 62 * s, 0, w - 240 * s, WHITE)
    else
      text(wide, "NEXT TRACK", 25 * s, 78 * s, 52 * s, 0, w - 240 * s, WHITE)
    end
    slanted(w - 144 * s, 26 * s, 110 * s, 52 * s, 14 * s, config.ACCENT_COLOR)
    text(wide, clockText(), 24 * s, w - 82 * s, 52 * s, 0.5, 84 * s, WHITE)

    lights(38 * s, 114 * s, 10 * s, 28 * s)
    local note = "Pick a track"
    if sent then note = "Vote sent"
    elseif voted ~= nil then note = "Sends at 0:01, you can still change" end
    text(plain, note, 17 * s, 180 * s, 114 * s, 0, w - 204 * s, voted ~= nil and WHITE or GREY)

    -- tracks
    if maxScroll > 0 and ui.windowHovered() then scroll = scroll - ui.mouseWheel() end
    scroll = math.max(0, math.min(maxScroll, scroll))
    local first = math.floor(scroll + 0.5)
    local last = math.min(#options, (first + shown) * cols)
    local gap = 10 * s
    local colW = (w - (maxScroll > 0 and 58 or 44) * s - (cols - 1) * gap) / cols -- room for the scroll bar
    for i = first * cols + 1, last do
      local row, col = math.floor((i - 1) / cols) - first, (i - 1) % cols
      drawTrack(options[i], 24 * s + col * (colW + gap), (HEAD + row * STEP) * s, colW, (STEP - 7) * s, s)
    end
    if maxScroll > 0 then
      local barTop, height = HEAD * s, (shown * STEP - 7) * s
      local barH = height * shown / rows
      local barY = barTop + (height - barH) * first / maxScroll
      ui.drawRectFilled(vec2(w - 19 * s, barTop), vec2(w - 14 * s, barTop + height), ROW)
      ui.drawRectFilled(vec2(w - 19 * s, barY), vec2(w - 14 * s, barY + barH), config.ACCENT_COLOR)
    end

    -- footer
    local footY = (HEAD + shown * STEP + 24) * s
    if maxScroll > 0 then
      local clicked, k = area("moreTracks", 24 * s, footY - 19 * s, 270 * s, 38 * s)
      text(plain, string.format("Scroll or click for more   %d-%d of %d", first * cols + 1, last, #options),
        16 * s, 26 * s, footY, 0, 264 * s, mix(GREY, WHITE, k))
      if clicked then scroll = first >= maxScroll and 0 or math.min(maxScroll, first + shown) end
    end
    local clicked, k = area("closeVote", w - 142 * s, footY - 19 * s, 122 * s, 38 * s)
    slanted(w - 142 * s, footY - 19 * s, 112 * s, 38 * s, 10 * s, mix(ROW, ROW_HOVER, k))
    text(wide, "CLOSE", 15 * s, w - 81 * s, footY, 0.5, 90 * s, WHITE)
    if clicked then open = false end
  end)
end

function script.drawUI()
  if #options == 0 or timeLeft <= 0 then return end
  local screen = ac.getUI().windowSize
  if open then drawList(screen) else drawButton(screen) end
end
