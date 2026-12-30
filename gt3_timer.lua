--[[
  GT3 MAP TIMER  -  CSP online script for AssettoServer
  Counts down to the map switch, and says TRACKVOTING IN PROGRESS while a track vote runs.
  Same look as gt3_track_vote.lua and gt3_leaderboard.lua.

  The time turns red in the last 90 seconds.
  Hover the timer with the mouse for the MOVE and HIDE buttons. In move mode: drag it with
  the mouse, scroll on it to resize, LOCK when done. The spot and size are saved on the
  player's PC. While it is hidden, hover the same spot and click SHOW MAP TIMER.

  HOW TO ADD IT
    In cfg/csp_extra_options.ini (and take the old gothic timer out of that server's file):

      [SCRIPT_GT3TIMER]
      SCRIPT = "https://raw.githubusercontent.com/assettotooking/DriftDelinquents/main/gt3_timer.lua"

    Anything in CONFIG below can be overridden in that section by the same name.
]]

---------------------------------------------------------------------
-- Config
---------------------------------------------------------------------
local CONFIG = ac.configValues({
  serverName      = '',     -- empty uses the real server name
  mapMinutes      = 0,      -- 0 uses the session length from the server, above 0 uses this many minutes
  warningSeconds  = 90,     -- when the time turns red
  voteSeconds     = 300,    -- same as VOTE_DURATION in gt3_track_vote.lua. Only matters if the
                            -- server's "Track vote ended" message is missed
  -- Look
  posX            = 0.98,   -- default position, as a fraction of the free screen space (0 = left, 1 = right)
  posY            = 0.04,   -- (0 = top, 1 = bottom)
  scale           = 0.8,    -- default size: 1 is bigger, 0.6 is small
  accentColor     = rgbm(0.84, 0, 0.11, 1),        -- racing red
  panelColor      = rgbm(0.045, 0.05, 0.06, 0.94), -- dark background
  fontZip         = 'https://raw.githubusercontent.com/assettotooking/DriftDelinquents/main/gt3_vote_assets.zip',
})

local WHITE, GREY = rgbm(1, 1, 1, 1), rgbm(0.68, 0.7, 0.74, 1)
local ROW = rgbm(0.13, 0.14, 0.16, 1)
local RED = rgbm(1, 0.33, 0.28, 1)

local frameTime, clockTime = 0, 0

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

local function mix(a, b, k)
  return rgbm(a.r + (b.r - a.r) * k, a.g + (b.g - a.g) * k, a.b + (b.b - a.b) * k, a.mult + (b.mult - a.mult) * k)
end

---------------------------------------------------------------------
-- Fonts (same zip as the track vote)
---------------------------------------------------------------------
local wide, plain = 'Arial', 'Arial' -- until the zip has downloaded
web.loadRemoteAssets(CONFIG.fontZip, function(err, folder)
  if err or not folder then
    ac.warn('[GT3 Timer] font download failed: ' .. tostring(err))
    return
  end
  wide = 'Michroma:' .. folder
  plain = 'Barlow:' .. folder .. ';Weight=Bold'
end)

---------------------------------------------------------------------
-- Track vote (same server messages the track vote script listens to)
---------------------------------------------------------------------
local voteLeft = 0 -- above 0 while a track vote is running

ac.onChatMessage(function(message, senderCarIndex)
  if senderCarIndex ~= -1 then return false end -- server messages only
  if message:find('Vote for next track', 1, true) then
    voteLeft = CONFIG.voteSeconds + 5
  elseif message:find('Track vote ended', 1, true) then
    voteLeft = 0
  end
  return false -- keep the message visible in chat
end)

---------------------------------------------------------------------
-- Time left on this map
---------------------------------------------------------------------
local total, remaining = nil, nil -- seconds, nil when unknown

local function updateTime()
  local sim = ac.getSim()
  total, remaining = nil, nil
  if CONFIG.mapMinutes > 0 then
    total = CONFIG.mapMinutes * 60
  else
    local session = ac.getSession(sim.currentSessionIndex)
    local minutes = session and session.durationMinutes or 0
    if minutes > 0 then total = minutes * 60 end
  end
  if total then
    remaining = clamp(total - math.max(0, sim.currentSessionTime or 0) / 1000, 0, total)
  end
end

local function clockText()
  if not remaining then return '--:--' end
  local t = math.ceil(remaining)
  local h, m, s = math.floor(t / 3600), math.floor(t / 60) % 60, t % 60
  if h > 0 then return string.format('%d:%02d:%02d', h, m, s) end
  return string.format('%d:%02d', m, s)
end

-- the name from the server's config, without the "ℹ8081" port tag AssettoServer adds
local shownName = CONFIG.serverName
local function serverName()
  if shownName == '' then
    local ok, name = pcall(ac.getServerName)
    if ok and type(name) == 'string' then
      shownName = name:gsub('%s*ℹ%d*.*$', ''):gsub('^%s+', ''):gsub('%s+$', '')
    end
  end
  return shownName
end

---------------------------------------------------------------------
-- Moving and resizing
---------------------------------------------------------------------
local PANEL_W, PANEL_H, BAR_H = 380, 110, 40 -- unscaled
local SCALE_MIN, SCALE_MAX = 0.5, 3

-- same save spot as the leaderboard (needs CSP 0.2.4, older ones keep it per server)
local defaults = { gt3TimerX = -1, gt3TimerY = -1, gt3TimerScale = -1 }
pcall(function() ac.storageSetPath('drift_delinquents') end)
local opened, store = pcall(function()
  local st = ac.storage(defaults)
  assert(type(st.gt3TimerX) == 'number')
  return st
end)
if not opened then store = table.clone(defaults) end

local uiScale = clamp(store.gt3TimerScale > 0 and store.gt3TimerScale or CONFIG.scale, SCALE_MIN, SCALE_MAX)
local uiPos = nil -- set on the first frame, when the screen size is known
local visible, moveMode, hovered = true, false, false
local grab, unsavedFor = nil, nil
local hiddenHint = 0 -- seconds left of the reminder how to get the timer back

-- The buttons sit under the timer, or above it when it is at the bottom of the screen.
local function buttonBar()
  local s = uiScale
  local y = uiPos.y + PANEL_H * s
  if y + BAR_H * s > ac.getUI().windowSize.y then y = uiPos.y - BAR_H * s end
  return vec2(uiPos.x, y), vec2(PANEL_W * s, BAR_H * s)
end

local function inside(p, pos, size)
  return p.x >= pos.x and p.x <= pos.x + size.x and p.y >= pos.y and p.y <= pos.y + size.y
end

local function updateMove(dt)
  local screen = ac.getUI().windowSize
  if not uiPos then
    uiPos = store.gt3TimerX >= 0 and vec2(store.gt3TimerX, store.gt3TimerY)
      or vec2(CONFIG.posX * math.max(0, screen.x - PANEL_W * uiScale), CONFIG.posY * math.max(0, screen.y - PANEL_H * uiScale))
  end

  local mouse = ui.mousePos()
  local onPanel = inside(mouse, uiPos, vec2(PANEL_W * uiScale, PANEL_H * uiScale))

  if not moveMode or not ui.mouseDown(ui.MouseButton.Left) then grab = nil end
  if moveMode then
    if onPanel and ui.mouseClicked(ui.MouseButton.Left) then grab = mouse - uiPos end
    if grab then
      uiPos = mouse - grab
      unsavedFor = 0
    elseif onPanel and ui.mouseWheel() ~= 0 then -- grows around its middle, so it stays under the mouse
      local old = uiScale
      uiScale = clamp(uiScale * 1.08 ^ ui.mouseWheel(), SCALE_MIN, SCALE_MAX)
      uiPos = uiPos - vec2(PANEL_W, PANEL_H) * ((uiScale - old) / 2)
      unsavedFor = 0
    end
  end

  uiPos = vec2(clamp(uiPos.x, 0, math.max(0, screen.x - PANEL_W * uiScale)),
               clamp(uiPos.y, 0, math.max(0, screen.y - PANEL_H * uiScale)))
  hovered = moveMode or onPanel or (hovered and inside(mouse, buttonBar()))

  -- saved a moment after the last change, so it is kept even if you leave without locking it
  if unsavedFor and not grab then
    unsavedFor = unsavedFor + dt
    if unsavedFor > 0.3 then
      unsavedFor = nil
      store.gt3TimerX, store.gt3TimerY = math.floor(uiPos.x + 0.5), math.floor(uiPos.y + 0.5)
      store.gt3TimerScale = math.floor(uiScale * 100 + 0.5) / 100
    end
  end
end

---------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------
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

-- a box leaning forward by "lean" pixels at the top
local function slanted(x, y, w, h, lean, color)
  ui.pathLineTo(vec2(x + lean, y))
  ui.pathLineTo(vec2(x + w + lean, y))
  ui.pathLineTo(vec2(x + w, y + h))
  ui.pathLineTo(vec2(x, y + h))
  ui.pathFillConvex(color)
end

-- chequered flag strip, leaning like the box next to it. "flip" swaps black and white.
local function chequers(x, y, cell, cols, rows, lean, flip)
  for r = 0, rows - 1 do
    for c = 0, cols - 1 do
      local shift = lean * (rows - 1 - r) / rows
      slanted(x + c * cell + shift, y + r * cell, cell, cell, lean / rows,
        (r + c + flip) % 2 == 0 and WHITE or rgbm(0.02, 0.02, 0.02, 1))
    end
  end
end

-- slanted button. Returns true when clicked.
local glow = {} -- per button: 0 is normal, 1 is fully hovered
local function button(id, str, size, x, y, w, h, color, s)
  ui.setCursor(vec2(x, y))
  local clicked = ui.invisibleButton(id, vec2(w, h))
  glow[id] = clamp((glow[id] or 0) + (ui.itemHovered() and frameTime or -frameTime) * 8, 0, 1)
  local lean = h * 0.25
  slanted(x, y, w - lean, h, lean, mix(color, WHITE, glow[id] * 0.18))
  text(wide, str, size, x + w / 2, y + h / 2, 0.5, w - lean - 10 * s, WHITE)
  return clicked
end

local function drawPanel()
  local s = uiScale
  local w, h = PANEL_W * s, PANEL_H * s
  -- takes the mouse only in move mode, so dragging doesn't click what is behind it
  ui.transparentWindow('gt3Timer', uiPos, vec2(w, h), true, moveMode, function()
    ui.drawRectFilled(vec2(0, 0), vec2(w, h), CONFIG.panelColor)

    -- red header: the server name, or the running vote
    local voting = voteLeft > 0
    local pulse = 0.5 + 0.5 * math.sin(clockTime * 5)
    ui.drawRectFilled(vec2(0, 0), vec2(w, 34 * s), voting and mix(CONFIG.accentColor, WHITE, pulse * 0.2) or CONFIG.accentColor)
    chequers(0, 0, 8.5 * s, 2, 4, 8 * s, voting and math.floor(clockTime * 3) % 2 or 0)
    if voting then
      text(wide, 'TRACKVOTING IN PROGRESS', 17 * s, 202 * s, 17 * s, 0.5, 332 * s, WHITE)
    else
      text(wide, 'MAP TIMER', 14 * s, 36 * s, 17 * s, 0, 120 * s, WHITE)
      text(plain, serverName(), 14 * s, w - 12 * s, 17 * s, 1, 200 * s, WHITE)
    end

    -- time left, pulsing red once the warning time is reached
    local ended = remaining == 0
    local color = WHITE
    if remaining and remaining <= CONFIG.warningSeconds then color = mix(RED, WHITE, pulse * 0.5) end
    text(plain, ended and 'MAP SWITCHING' or 'MAP SWITCHES IN', 18 * s, 16 * s, 69 * s, 0, 140 * s, GREY)
    text(wide, clockText(), 42 * s, w - 14 * s, 68 * s, 1, 206 * s, color)

    ui.drawRectFilled(vec2(0, h - 5 * s), vec2(w, h), ROW)
    if remaining then
      ui.drawRectFilled(vec2(0, h - 5 * s), vec2(w * remaining / total, h), CONFIG.accentColor)
    end

    if moveMode then
      ui.drawRectFilled(vec2(0, 34 * s), vec2(w, h), rgbm(0, 0, 0, 0.8))
      text(plain, 'DRAG TO MOVE, SCROLL TO RESIZE', 18 * s, w / 2, 72 * s, 0.5, w * 0.92, WHITE)
    end
  end)
end

-- MOVE / HIDE, shown while the mouse is on the timer
local function drawButtons()
  local s = uiScale
  local pos, size = buttonBar()
  ui.transparentWindow('gt3TimerButtons', pos, size, true, true, function()
    ui.drawRectFilled(vec2(0, 0), size, CONFIG.panelColor)
    if button('gt3TimerMove', moveMode and 'LOCK' or 'MOVE', 12 * s, 8 * s, 5 * s, 178 * s, 30 * s,
      moveMode and CONFIG.accentColor or ROW, s) then moveMode = not moveMode end
    if button('gt3TimerHide', 'HIDE', 12 * s, 194 * s, 5 * s, 178 * s, 30 * s, ROW, s) then
      visible, moveMode, hovered, hiddenHint = false, false, false, 5
    end
  end)
end

-- While hidden: nothing, except a SHOW button when the mouse is where the timer was.
local function drawHidden(dt)
  hiddenHint = hiddenHint - dt
  local s = uiScale
  local size = vec2(PANEL_W * s, 34 * s)
  if inside(ui.mousePos(), uiPos, size) then
    ui.transparentWindow('gt3TimerShow', uiPos, size, true, true, function()
      if button('gt3TimerShowButton', 'SHOW MAP TIMER', 14 * s, 0, 0, size.x, size.y, CONFIG.accentColor, s) then
        visible, hiddenHint = true, 0
      end
    end)
  elseif hiddenHint > 0 then
    ui.transparentWindow('gt3TimerHint', uiPos, size, true, false, function()
      ui.drawRectFilled(vec2(0, 0), size, CONFIG.panelColor)
      text(plain, 'HOVER HERE TO SHOW THE MAP TIMER AGAIN', 16 * s, size.x / 2, 17 * s, 0.5, size.x * 0.94, WHITE)
    end)
  end
end

---------------------------------------------------------------------
-- CSP callbacks
---------------------------------------------------------------------
function script.update(dt)
  frameTime, clockTime = dt, clockTime + dt
  if voteLeft > 0 then voteLeft = voteLeft - dt end
  updateTime()
end

function script.drawUI()
  local dt = ac.getUI().dt
  updateMove(dt)
  if visible then
    drawPanel()
    if hovered then drawButtons() end
  else
    drawHidden(dt)
  end
end
