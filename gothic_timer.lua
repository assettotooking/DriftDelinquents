--[[
  GOTHIC TIMER  -  CSP online script for AssettoServer
  Shows a countdown until the map ends, a server name, a custom background,
  and flashes red when the warning time (default 90 seconds) is reached.

  MOVE / RESIZE (each player, in game)
  Hover the panel with the mouse cursor, then:
    - Hold left mouse button and drag      -> move the panel
    - Mouse wheel, or drag the bottom-right corner -> make it bigger / smaller
    - Double-click                          -> reset to the default position/size
    - HIDE button (top-right corner)        -> hide the timer
  When it is hidden, hover the same spot and click SHOW to get it back.
  It is also back after a rejoin or map switch.
  POS_X / POS_Y / SCALE below are only the defaults for players who haven't
  moved it yet (and what double-click resets to).

  HOW TO ADD IT
  1. Host this file somewhere with a direct link (e.g. your server's wwwroot
     folder -> http://<ip>:<http port>/static/gothic_timer.lua, or a Pastebin raw link).
  2. In your server's cfg/csp_extra_options.ini add:

       [SCRIPT_GOTHICTIMER]
       SCRIPT = "https://your-link/gothic_timer.lua"
       SERVER_NAME = "My Server Name"
       WARNING_SECONDS = 90
       MAP_DURATION_MINUTES = 0
       BACKGROUND_URL = ""
       POS_X = 0.5
       POS_Y = 0.03
       SCALE = 0.77
       BG_DARKEN = 0.45

     Every setting is optional. Anything you leave out uses the default
     written in the config table below.

  SETTINGS
  SERVER_NAME           Text shown at the top of the panel. Empty = real server name.
  WARNING_SECONDS       When the countdown reaches this, the timer turns red and
                        flashes (default 90; 120 would be 2 minutes).
  MAP_DURATION_MINUTES  0 = use the session length from the server.
                        Above 0 = use this many minutes instead (counted from the
                        start of the session, so everyone sees the same time).
  BACKGROUND_URL        Direct link to a PNG/JPG for the panel background. Leave
                        empty to use background.png from ASSETS_URL, or a plain
                        dark panel.
  ASSETS_URL            (Optional) Direct link to a .zip containing background.png.
  POS_X / POS_Y         Default panel position as a fraction of the screen
                        (X = centre of the panel, Y = top edge).
  SCALE                 Default size of the panel.
  BG_DARKEN             0 - 1, how much the background image is darkened so the
                        text stays readable.
  VOTE_SECONDS          How long a track vote lasts. Only used to clear the vote text
                        if the server's "Track vote ended" message is missed.
  OVERLAP               How far the timer numbers slide over each other.
                        0 = side by side, 0.2 = default, 0.35 = very tight.
  FONT                  Used for the mouse help text, and for everything until the
                        timer font has downloaded.
  FONT_ZIP              Zip with the timer fonts (gothic_timer_assets.zip).
]]

local cfg = ac.configValues({
  SERVER_NAME = '',
  MAP_DURATION_MINUTES = 0,
  WARNING_SECONDS = 90,
  BACKGROUND_URL = '',
  ASSETS_URL = '',
  OVERLAP = 0.2,
  FONT = 'Segoe UI',
  FONT_ZIP = 'https://raw.githubusercontent.com/assettotooking/DriftDelinquents/main/gothic_timer_assets.zip',
  POS_X = 0.95,
  POS_Y = 0.02,
  SCALE = 0.77,
  BG_DARKEN = 0.45,
  TEXT_COLOR = rgbm(0.65, 0.01, 0.96, 1),  -- server name and numbers, same purple as the vote app
  LABEL_COLOR = rgbm(0.45, 0.8, 1, 1),     -- "MAP SWITCHES IN", light blue
  VOTE_SECONDS = 100,                      -- same as VOTE_DURATION in the track voting script
})

local sim = ac.getSim()

local BASE_W, BASE_H = 380, 142
local MIN_SCALE, MAX_SCALE = 0.4, 3.0

local state = {
  remaining = nil, -- seconds left, nil when unknown
  total = nil,     -- total map length in seconds, nil when unknown
}

local assetsFolder = nil
local drawUICalled = false
local fallbackTimer = 0

---------------------------------------------------------------------------
-- Saved position / size (stored on the player's PC)
---------------------------------------------------------------------------

-- No more permanent saving. Position/size only last for the current session.
local live = { posX = cfg.POS_X, posY = cfg.POS_Y, scale = cfg.SCALE }
local saveTimer = 0          -- kept only so the rest of the code doesn’t explode
local dragging, resizing = false, false
local hidden, hiddenFor = false, 0 -- hiddenFor = seconds since HIDE was clicked

local function savePosition()
  -- intentionally empty – we don’t want to remember your shitty placement
end

local function resetPosition()
  live.posX, live.posY, live.scale = cfg.POS_X, cfg.POS_Y, cfg.SCALE
end

---------------------------------------------------------------------------
-- Share links
---------------------------------------------------------------------------

-- Turns normal share links into direct download links.
local function directLink(url)
  if not url or url == '' then return url end

  -- Google Drive: /file/d/<id>/view, /open?id=<id>, /uc?id=<id>
  local id = url:match('drive%.google%.com/file/d/([%w_%-]+)')
          or url:match('drive%.google%.com/open%?id=([%w_%-]+)')
          or url:match('drive%.google%.com/uc%?[^%s]-id=([%w_%-]+)')
  if id then
    return 'https://drive.google.com/uc?export=download&id=' .. id
  end

  -- Dropbox: make sure it ends up as dl=1
  if url:find('dropbox.com', 1, true) then
    if url:find('dl=0', 1, true) then
      url = (url:gsub('dl=0', 'dl=1'))
    elseif not url:find('dl=1', 1, true) then
      url = url .. (url:find('?', 1, true) and '&' or '?') .. 'dl=1'
    end
  end

  return url
end

---------------------------------------------------------------------------
-- Optional background zip (ASSETS_URL)
---------------------------------------------------------------------------

do
  local url = directLink(cfg.ASSETS_URL)
  if url and url ~= '' then
    local ok, err = pcall(function()
      web.loadRemoteAssets(url, function(downloadErr, folder)
        if downloadErr or not folder then
          ac.warn('[GothicTimer] could not download assets: ' .. tostring(downloadErr))
          return
        end
        assetsFolder = folder
      end)
    end)
    if not ok then ac.warn('[GothicTimer] asset loading failed: ' .. tostring(err)) end
  end
end

---------------------------------------------------------------------------
-- Timer fonts (DD Timer is a cleaner version of the track vote font)
---------------------------------------------------------------------------

local bigFont, smallFont = nil, nil -- nil until the zip has downloaded

do
  local ok, err = pcall(function()
    web.loadRemoteAssets(cfg.FONT_ZIP, function(downloadErr, folder)
      if downloadErr or not folder then
        ac.warn('[GothicTimer] font download failed: ' .. tostring(downloadErr))
        return
      end
      bigFont = 'DD Timer:' .. folder
      smallFont = 'New Rocker:' .. folder
    end)
  end)
  if not ok then ac.warn('[GothicTimer] font loading failed: ' .. tostring(err)) end
end

---------------------------------------------------------------------------
-- Track vote (same server messages the track voting script listens to)
---------------------------------------------------------------------------

local voteLeft = 0 -- above 0 while a track vote is running

ac.onChatMessage(function(message, senderCarIndex)
  if senderCarIndex ~= -1 then return false end -- server messages only
  if message:find('Vote for next track', 1, true) then
    voteLeft = (tonumber(cfg.VOTE_SECONDS) or 100) + 5
  elseif message:find('Track vote ended', 1, true) then
    voteLeft = 0
  end
  return false -- keep the message visible in chat
end)

---------------------------------------------------------------------------
-- Time keeping
---------------------------------------------------------------------------

local function getTotalSeconds()
  local manual = tonumber(cfg.MAP_DURATION_MINUTES) or 0
  if manual > 0 then return manual * 60 end

  local ok, mins = pcall(function()
    return ac.getSession(sim.currentSessionIndex).durationMinutes
  end)
  if ok and mins and mins > 0 then return mins * 60 end
  return nil
end

local function formatTime(seconds)
  seconds = math.max(0, math.ceil(seconds))
  local h = math.floor(seconds / 3600)
  local m = math.floor((seconds % 3600) / 60)
  local s = seconds % 60
  if h > 0 then return string.format('%d:%02d:%02d', h, m, s) end
  return string.format('%02d:%02d', m, s)
end

local function tick()
  local total = getTotalSeconds()
  state.total = total
  if not total then
    state.remaining = nil
    return
  end

  local elapsed = math.max(0, (sim.currentSessionTime or 0) / 1000)
  local remaining = math.max(0, total - elapsed)
  state.remaining = remaining
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

local function textCentered(text, fontSize, y, color, width)
  local size = ui.measureDWriteText(text, fontSize)
  ui.dwriteDrawText(text, fontSize, vec2((width - size.x) / 2, y), color)
end

-- Text with a black edge, so layers stay readable where they overlap.
local BLACK = rgbm(0, 0, 0, 1)
local AROUND = { {-1,0}, {1,0}, {0,-1}, {0,1}, {-0.7,-0.7}, {0.7,-0.7}, {-0.7,0.7}, {0.7,0.7} }

local function outlined(text, fontSize, pos, color, edge)
  for _, o in ipairs(AROUND) do
    ui.dwriteDrawText(text, fontSize, pos + vec2(o[1] * edge, o[2] * edge), BLACK)
  end
  ui.dwriteDrawText(text, fontSize, pos, color)
end

-- One centred line in the given font, shrunk if it is wider than the panel.
local function textFitted(font, text, fontSize, centerY, color, width)
  ui.pushDWriteFont(font or cfg.FONT)
  local m = ui.measureDWriteText(text, fontSize)
  local maxWidth = width * 0.94
  if m.x > maxWidth then
    fontSize = fontSize * maxWidth / m.x
    m = ui.measureDWriteText(text, fontSize)
  end
  outlined(text, fontSize, vec2((width - m.x) / 2, centerY - m.y / 2), color, 1.6 * live.scale)
  ui.popDWriteFont()
end

-- Every digit gets an equally wide slot, so the timer never jumps sideways.
-- Slots are narrower than the digits, so each number overlaps the one before it,
-- and every other number sits a little lower.
local function drawTimer(font, text, fontSize, centerY, color, width)
  ui.pushDWriteFont(font or cfg.FONT)
  local overlap = font and math.clamp(tonumber(cfg.OVERLAP) or 0, 0, 0.4) or 0
  local digitW = ui.measureDWriteText('4', fontSize).x * (1 - overlap)
  local colonW = ui.measureDWriteText(':', fontSize).x
  local total = 0
  for ch in text:gmatch('.') do total = total + (ch == ':' and colonW or digitW) end

  local x, index = (width - total) / 2, 0
  for ch in text:gmatch('.') do
    local slot = ch == ':' and colonW or digitW
    local m = ui.measureDWriteText(ch, fontSize)
    local drop = 0
    if ch ~= ':' then
      index = index + 1
      drop = (index % 2 == 0 and 1 or -1) * overlap * 0.15 * fontSize
    end
    outlined(ch, fontSize, vec2(x + (slot - m.x) / 2, centerY + drop - m.y / 2), color, 2.2 * live.scale)
    x = x + slot
  end
  ui.popDWriteFont()
end

local function drawBackground(size)
  -- solid base so the panel is readable even if the image is missing or still loading
  ui.drawRectFilled(vec2(0, 0), size, rgbm(0.05, 0.05, 0.08, 0.0))

  local source = nil
  if cfg.BACKGROUND_URL and cfg.BACKGROUND_URL ~= '' then
    source = cfg.BACKGROUND_URL
  elseif assetsFolder and io.fileExists(assetsFolder .. '/background.png') then
    source = assetsFolder .. '/background.png'
  end

  if source then
    -- "cover" fit: fill the panel and crop the overflow instead of stretching
    local uv1, uv2 = vec2(0, 0), vec2(1, 1)
    local okSize, imgSize = pcall(ui.imageSize, source)
    if okSize and imgSize and imgSize.x > 0 and imgSize.y > 0 then
      local panelAspect = size.x / size.y
      local imgAspect = imgSize.x / imgSize.y
      if imgAspect > panelAspect then
        local w = panelAspect / imgAspect
        uv1.x, uv2.x = (1 - w) / 2, 1 - (1 - w) / 2
      else
        local h = imgAspect / panelAspect
        uv1.y, uv2.y = (1 - h) / 2, 1 - (1 - h) / 2
      end
    end
    ui.drawImage(source, vec2(0, 0), size, rgbm.colors.white, uv1, uv2)
    ui.drawRectFilled(vec2(0, 0), size, rgbm(0, 0, 0, cfg.BG_DARKEN))
  end
end

-- HIDE / SHOW button in the top-right corner of the panel.
local HIDE_HINT_SECONDS = 5

local function hideButtonSize()
  return vec2(58 * live.scale, 24 * live.scale)
end

local function drawHideButton(text, p1, p2, hot)
  local s = live.scale
  ui.drawRectFilled(p1, p2, hot and cfg.TEXT_COLOR or rgbm(0, 0, 0, 0.8), 4 * s)
  ui.drawRect(p1, p2, cfg.TEXT_COLOR, 4 * s)
  ui.pushDWriteFont(cfg.FONT)
  local m = ui.measureDWriteText(text, 13 * s)
  ui.dwriteDrawText(text, 13 * s, (p1 + p2 - m) / 2, rgbm(1, 1, 1, 1))
  ui.popDWriteFont()
end

-- Mouse handling for moving / resizing. Called from inside the panel's window.
local function handleMouse(size, screen, hovered)
  local s = live.scale
  local gripSize = 20 * s
  local gripP1 = vec2(size.x - gripSize, size.y - gripSize)

  local overGrip, overHide = false, false
  if hovered and not dragging and not resizing then
    local okGrip, res = pcall(ui.rectHovered, gripP1, size)
    overGrip = okGrip and res or false
    local btn = hideButtonSize()
    local okHide, resHide = pcall(ui.rectHovered, vec2(size.x - btn.x, 0), vec2(size.x, btn.y))
    overHide = okHide and resHide or false
  end

  -- checked first, so clicking HIDE never drags or resets the panel
  if overHide then
    if ui.mouseClicked(ui.MouseButton.Left) then hidden, hiddenFor = true, 0 end
    return overGrip, overHide
  end

  if hovered and not dragging and not resizing then
    if ui.mouseDoubleClicked(ui.MouseButton.Left) then
      resetPosition()
      return overGrip
    end
    if ui.mouseClicked(ui.MouseButton.Left) then
      if overGrip then resizing = true else dragging = true end
    end

    local wheel = ui.mouseWheel()
    if wheel ~= 0 then
      live.scale = math.clamp(live.scale * (1.08 ^ wheel), MIN_SCALE, MAX_SCALE)
      saveTimer = 0.6
    end
  end

  if dragging or resizing then
    if ui.mouseDown(ui.MouseButton.Left) then
      local delta = ui.mouseDelta()
      if dragging then
        live.posX = live.posX + delta.x / screen.x
        live.posY = live.posY + delta.y / screen.y
      else
        -- panel is centred horizontally, so double the change to keep the corner under the cursor
        live.scale = math.clamp(live.scale + 2 * delta.x / BASE_W, MIN_SCALE, MAX_SCALE)
      end
    else
      dragging, resizing = false, false
      savePosition()
    end
  end

  return overGrip
end

local function drawHoverOverlay(size, accent, overGrip, overHide)
  local s = live.scale

  -- outline
  ui.drawRect(vec2(1, 1), size - 1, accent)

  -- help strip along the bottom
  local stripH = 20 * s
  ui.drawRectFilled(vec2(0, size.y - stripH), size, rgbm(0, 0, 0, 0.7))
  textCentered('Drag: move   |   Scroll / corner: size   |   Double-click: reset',
    10 * s, size.y - stripH + 4 * s, rgbm(0.9, 0.9, 0.9, 1), size.x)

  -- resize grip in the bottom-right corner
  local c = (overGrip or resizing) and rgbm.colors.white or accent
  local g = 14 * s
  local x2, y2 = size.x - 4 * s, size.y - 4 * s
  ui.drawLine(vec2(x2 - g, y2), vec2(x2, y2 - g), c, 2)
  ui.drawLine(vec2(x2 - g * 0.5, y2), vec2(x2, y2 - g * 0.5), c, 2)

  local btn = hideButtonSize()
  drawHideButton('HIDE', vec2(size.x - btn.x, 0), vec2(size.x, btn.y), overHide)
end

-- While hidden: nothing on screen, except SHOW when the mouse is on the spot where
-- HIDE was. Right after hiding, a short reminder tells the player where that is.
local function drawHidden(pos, size)
  local btn = hideButtonSize()
  local hint = hiddenFor < HIDE_HINT_SECONDS
  if hint then
    ui.transparentWindow('gothicTimerHint', pos, vec2(size.x - btn.x, btn.y), true, false, function()
      textFitted(nil, 'Timer hidden, hover here to show it', 13 * live.scale, btn.y / 2,
        rgbm(0.9, 0.9, 0.9, 1), size.x - btn.x)
    end)
  end
  ui.transparentWindow('gothicTimerShow', pos + vec2(size.x - btn.x, 0), btn, true, true, function()
    local hovered = ui.windowHovered()
    if hovered or hint then drawHideButton('SHOW', vec2(0, 0), btn, hovered) end
    -- the short wait keeps a double-click on HIDE from bringing it straight back
    if hovered and hiddenFor > 0.4 and ui.mouseClicked(ui.MouseButton.Left) then hidden = false end
  end)
end

local function drawPanel()
  local screen = ac.getUI().windowSize
  local s = live.scale
  local size = vec2(BASE_W * s, BASE_H * s)

  -- keep the panel fully on screen
  local halfFrac = math.min(size.x / 2 / screen.x, 0.5)
  live.posX = math.clamp(live.posX, halfFrac, 1 - halfFrac)
  live.posY = math.clamp(live.posY, 0, math.max(0, 1 - size.y / screen.y))
  local pos = vec2(screen.x * live.posX - size.x / 2, screen.y * live.posY)

  if hidden then
    drawHidden(pos, size)
    return
  end

  ui.transparentWindow('gothicTimerPanel', pos, size, true, true, function()
    ui.pushDWriteFont(cfg.FONT)

    drawBackground(size)

    local accent = cfg.TEXT_COLOR
    local remaining = state.remaining
    local inWarning = remaining ~= nil and remaining <= cfg.WARNING_SECONDS
    local ended = remaining ~= nil and remaining <= 0

    -- server name
    local name = cfg.SERVER_NAME
    if not name or name == '' then
      local okName, serverName = pcall(ac.getServerName)
      name = (okName and serverName and serverName ~= '') and serverName or 'SERVER'
    end
    name = string.upper(name)
    if bigFont then name = '{' .. name .. '}' end -- { and } are the thorn wings in DD Timer
    -- timer (pulses red once the warning time is reached)
    local timerColor = cfg.TEXT_COLOR
    if inWarning then
      local pulse = 0.55 + 0.45 * math.sin(os.clock() * 6)
      timerColor = rgbm(1, 0.25 + 0.2 * (1 - pulse), 0.2, 1)
    end
    local timerText = remaining and formatTime(remaining) or '--:--'
    -- layers from back to front: timer, label, server name
    drawTimer(bigFont, timerText, 74 * s, 98 * s, timerColor, size.x)

    local label = ended and 'MAP SWITCHING' or 'MAP SWITCHES IN'
    if voteLeft > 0 then label = 'TRACKVOTING IN PROGRESS' end
    textFitted(smallFont, label, 19 * s, 51 * s, cfg.LABEL_COLOR, size.x)
    textFitted(bigFont, name, 24 * s, 20 * s, cfg.TEXT_COLOR, size.x)

    -- mouse: move / resize / reset
    local hovered = ui.windowHovered()
    local overGrip, overHide = handleMouse(size, screen, hovered)
    if hovered or dragging or resizing then
      drawHoverOverlay(size, accent, overGrip, overHide)
    end

    ui.popDWriteFont()
  end)
end

---------------------------------------------------------------------------
-- CSP callbacks
---------------------------------------------------------------------------

function script.drawUI(dt)
  drawUICalled = true
  drawPanel()
end

function script.update(dt)
  tick()
  if voteLeft > 0 then voteLeft = voteLeft - dt end
  if hidden then hiddenFor = hiddenFor + dt end

  -- save a moment after the player stops scrolling to resize
  if saveTimer > 0 and not dragging and not resizing then
    saveTimer = saveTimer - dt
    if saveTimer <= 0 then savePosition() end
  end

  -- Safety net: if this CSP build never calls script.drawUI, draw from update instead.
  if not drawUICalled then
    fallbackTimer = fallbackTimer + dt
    if fallbackTimer > 2 then drawPanel() end
  end
end
