--[[
  GOTHIC TIMER  -  CSP online script for AssettoServer
  Shows a countdown until the map ends, a server name, a custom background,
  and plays a sound when the warning time (default 30 seconds) is reached.

  MOVE / RESIZE (each player, in game)
  Hover the panel with the mouse cursor, then:
    - Hold left mouse button and drag      -> move the panel
    - Mouse wheel, or drag the bottom-right corner -> make it bigger / smaller
    - Double-click                          -> reset to the default position/size
  POS_X / POS_Y / SCALE below are only the defaults for players who haven't
  moved it yet (and what double-click resets to).

  HOW TO ADD IT
  1. Host this file somewhere with a direct link (e.g. your server's wwwroot
     folder -> http://<ip>:<http port>/static/gothic_timer.lua, or a Pastebin raw link).
  2. In your server's cfg/csp_extra_options.ini add:

       [SCRIPT_GOTHICTIMER]
       SCRIPT = "https://your-link/gothic_timer.lua"
       SERVER_NAME = "My Server Name"
       SOUND_URL = "https://your-link/warning.mp3"
       SOUND_VOLUME = 0.4
       WARNING_SECONDS = 30
       TEST_SOUND = 0
       MAP_DURATION_MINUTES = 0
       BACKGROUND_URL = ""
       SHOW_TOAST = 1
       POS_X = 0.5
       POS_Y = 0.03
       SCALE = 1.0
       BG_DARKEN = 0.45

     Every setting is optional. Anything you leave out uses the default
     written in the config table below.

  SETTINGS
  SERVER_NAME           Text shown at the top of the panel. Empty = real server name.
  SOUND_URL             Link to the warning sound (mp3 / ogg / wav). It is played
                        straight from the link with CSP's media player, the same way
                        the Drift Counter plays its PB sound. You can paste:
                          - a direct link to the file, or
                          - a normal Google Drive share link (the file must be set
                            to "Anyone with the link"), or
                          - a normal Dropbox share link.
                        Drive and Dropbox share links are converted automatically.
  SOUND_VOLUME          0.0 - 1.0
  WARNING_SECONDS       When the countdown reaches this, the sound plays (default 30;
                        120 would be 2 minutes).
  TEST_SOUND            1 = for testing: plays the sound about 3 seconds after you
                        join and shows a pop-up. Set back to 0 for normal use.
  MAP_DURATION_MINUTES  0 = use the session length from the server.
                        Above 0 = use this many minutes instead (counted from the
                        start of the session, so everyone sees the same time).
  BACKGROUND_URL        Direct link to a PNG/JPG for the panel background. Leave
                        empty to use background.png from ASSETS_URL, or a plain
                        dark panel.
  ASSETS_URL            (Optional) Direct link to a .zip containing background.png.
  SHOW_TOAST            1 = also show a pop-up message at the warning time.
  POS_X / POS_Y         Default panel position as a fraction of the screen
                        (X = centre of the panel, Y = top edge).
  SCALE                 Default size of the panel.
  BG_DARKEN             0 - 1, how much the background image is darkened so the
                        text stays readable.
  OVERLAP               How far the timer numbers slide over each other.
                        0 = side by side, 0.2 = default, 0.35 = very tight.
  FONT                  Used for the mouse help text, and for everything until the
                        timer font has downloaded.
  FONT_ZIP              Zip with the timer fonts and bar images (dd_timer_assets_v3.zip).
]]

local cfg = ac.configValues({
  SERVER_NAME = '',
  MAP_DURATION_MINUTES = 0,
  WARNING_SECONDS = 30,
  BACKGROUND_URL = '',
  SOUND_URL = 'https://drive.google.com/file/d/1jIimgXElV90IJxu3Fs1oxjRmj2ni270A/view?usp=sharing',
  ASSETS_URL = '',
  SOUND_VOLUME = 0.4,
  TEST_SOUND = false,
  SHOW_TOAST = true,
  OVERLAP = 0.2,
  FONT = 'Segoe UI',
  FONT_ZIP = 'https://raw.githubusercontent.com/assettotooking/DriftDelinquents/main/dd_timer_assets_v3.zip',
  POS_X = 0.95,
  POS_Y = 0.02,
  SCALE = 0.90,
  BG_DARKEN = 0.45,
  ACCENT_COLOR = rgbm(0.55, 0.15, 0.85, 1),
})

local sim = ac.getSim()

local BASE_W, BASE_H = 380, 168
local MIN_SCALE, MAX_SCALE = 0.4, 3.0

local state = {
  remaining = nil, -- seconds left, nil when unknown
  total = nil,     -- total map length in seconds, nil when unknown
  last = nil,      -- remaining value of the previous frame
}

local assetsFolder = nil
local drawUICalled = false
local fallbackTimer = 0
local testTimer = cfg.TEST_SOUND and 3 or nil

---------------------------------------------------------------------------
-- Saved position / size (stored on the player's PC)
---------------------------------------------------------------------------

-- No more permanent saving. Position/size only last for the current session.
local live = { posX = cfg.POS_X, posY = cfg.POS_Y, scale = cfg.SCALE }
local saveTimer = 0          -- kept only so the rest of the code doesn’t explode
local dragging, resizing = false, false

local function savePosition()
  -- intentionally empty – we don’t want to remember your shitty placement
end

local function resetPosition()
  live.posX, live.posY, live.scale = cfg.POS_X, cfg.POS_Y, cfg.SCALE
end

---------------------------------------------------------------------------
-- Warning sound (played from SOUND_URL with CSP's media player)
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

-- Writes to the CSP log, and (with TEST_SOUND = 1) also shows a pop-up in game.
local function reportSound(ok, message)
  if ok then ac.log('[GothicTimer] ' .. message) else ac.warn('[GothicTimer] ' .. message) end
  if cfg.TEST_SOUND then
    pcall(function()
      local icon = ok and (ui.Icons.Confirm or ui.Icons.Warning) or ui.Icons.Warning
      ui.toast(icon, 'Gothic Timer sound: ' .. message)
    end)
  end
end

-- Same setup the Drift Counter uses for its PB sound.
local soundPlayer = nil

do
  local url = directLink(cfg.SOUND_URL)
  if url and url ~= '' then
    local ok, player = pcall(function()
      local p = ui.MediaPlayer()
      p:setSource(url)
      p:setVolume(cfg.SOUND_VOLUME)
      p:setLooping(false)
      return p
    end)
    if ok and player then
      soundPlayer = player
      ac.log('[GothicTimer] sound player ready for ' .. url)
    else
      reportSound(false, 'could not create the sound player: ' .. tostring(player))
    end
  end
end

local function playSound()
  if not soundPlayer then
    ac.warn('[GothicTimer] no sound player (check SOUND_URL)')
    return false
  end
  local ok, err = pcall(function()
    soundPlayer:setVolume(cfg.SOUND_VOLUME)
    soundPlayer:setCurrentTime(0) -- restart from the beginning if it is still playing
    soundPlayer:play()
  end)
  if not ok then ac.warn('[GothicTimer] could not play the sound: ' .. tostring(err)) end
  return ok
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

local bigFont, smallFont, barFolder = nil, nil, nil -- nil until the zip has downloaded

do
  local ok, err = pcall(function()
    web.loadRemoteAssets(cfg.FONT_ZIP, function(downloadErr, folder)
      if downloadErr or not folder then
        ac.warn('[GothicTimer] font download failed: ' .. tostring(downloadErr))
        return
      end
      bigFont = 'DD Timer:' .. folder
      smallFont = 'New Rocker:' .. folder
      barFolder = folder
    end)
  end)
  if not ok then ac.warn('[GothicTimer] font loading failed: ' .. tostring(err)) end
end

local function playWarning()
  playSound()
  if cfg.SHOW_TOAST then
    pcall(function()
      local mins = math.floor(cfg.WARNING_SECONDS / 60)
      local text = mins >= 1 and ('Map switches in ' .. mins .. (mins == 1 and ' minute' or ' minutes'))
        or ('Map switches in ' .. cfg.WARNING_SECONDS .. ' seconds')
      ui.toast(ui.Icons.Warning, text)
    end)
  end
end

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
    state.last = nil
    return
  end

  local elapsed = math.max(0, (sim.currentSessionTime or 0) / 1000)
  local remaining = math.max(0, total - elapsed)
  local threshold = cfg.WARNING_SECONDS

  -- Only play when the countdown actually crosses the threshold, so players who
  -- join with less than 2 minutes left don't get the sound the moment they load in.
  if state.last and state.last > threshold and remaining <= threshold and remaining > 0 then
    playWarning()
  end

  state.last = remaining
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

-- Forged iron bar with a glowing fill. The images are 380 x 28 units and the
-- fill runs from x = 12 to x = 368 inside them.
local BAR_W, BAR_H, FILL_X1, FILL_X2 = 380, 28, 12, 368

local function drawBar(size, s, fraction, color)
  local centerY = size.y - 14 * s

  if not barFolder then -- plain bar until the images have downloaded
    local x1, x2 = 12 * s, size.x - 12 * s
    local y1, y2 = centerY - 2.5 * s, centerY + 2.5 * s
    ui.drawRectFilled(vec2(x1, y1), vec2(x2, y2), rgbm(1, 1, 1, 0.15))
    if fraction then
      ui.drawRectFilled(vec2(x1, y1), vec2(x1 + (x2 - x1) * fraction, y2), color)
    end
    return
  end

  local top = centerY - BAR_H / 2 * s
  local p1, p2 = vec2(0, top), vec2(BAR_W * s, top + BAR_H * s)
  -- hot white glow on the burning edge, slowly pulsing
  local bright = rgbm(1, 0.85, 1, 0.8 + 0.2 * math.sin(os.clock() * 3))

  ui.drawImage(barFolder .. '/bar_frame.png', p1, p2, rgbm.colors.white)

  if fraction and fraction > 0 then
    local edge = FILL_X1 + (FILL_X2 - FILL_X1) * fraction
    ui.drawImage(barFolder .. '/bar_fill.png', p1, vec2(edge * s, p2.y), color,
      vec2(0, 0), vec2(edge / BAR_W, 1))
    ui.drawImage(barFolder .. '/bar_ember.png', vec2((edge - 14) * s, top),
      vec2((edge + 14) * s, top + 28 * s), bright)
  end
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

-- Mouse handling for moving / resizing. Called from inside the panel's window.
local function handleMouse(size, screen, hovered)
  local s = live.scale
  local gripSize = 20 * s
  local gripP1 = vec2(size.x - gripSize, size.y - gripSize)

  local overGrip = false
  if hovered and not dragging and not resizing then
    local okGrip, res = pcall(ui.rectHovered, gripP1, size)
    overGrip = okGrip and res or false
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

local function drawHoverOverlay(size, accent, overGrip)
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

  ui.transparentWindow('gothicTimerPanel', pos, size, true, true, function()
    ui.pushDWriteFont(cfg.FONT)

    drawBackground(size)

    local accent = cfg.ACCENT_COLOR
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
    local timerColor = rgbm.colors.white
    if inWarning then
      local pulse = 0.55 + 0.45 * math.sin(os.clock() * 6)
      timerColor = rgbm(1, 0.25 + 0.2 * (1 - pulse), 0.2, 1)
    end
    local timerText = remaining and formatTime(remaining) or '--:--'
    -- layers from back to front: bar, timer, label, server name
    local fraction = nil
    if remaining and state.total and state.total > 0 then
      fraction = math.clamp(remaining / state.total, 0, 1)
    end
    drawBar(size, s, fraction, inWarning and rgbm(1, 0.25, 0.2, 1) or accent)
    drawTimer(bigFont, timerText, 92 * s, 107 * s, timerColor, size.x)

    local label = ended and 'MAP SWITCHING' or 'MAP SWITCHES IN'
    textFitted(smallFont, label, 19 * s, 51 * s, rgbm(0.86, 0.66, 1, 1), size.x)
    textFitted(bigFont, name, 24 * s, 20 * s, rgbm.colors.white, size.x)

    -- mouse: move / resize / reset
    local hovered = ui.windowHovered()
    local overGrip = handleMouse(size, screen, hovered)
    if hovered or dragging or resizing then
      drawHoverOverlay(size, accent, overGrip)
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

  -- TEST_SOUND: play the sound once, a few seconds after joining
  if testTimer then
    testTimer = testTimer - dt
    if testTimer <= 0 then
      testTimer = nil
      local ok = playSound()
      reportSound(ok, ok and 'test: playing now (hear nothing? the link is not playable)'
        or 'test: could not start the sound')
    end
  end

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
