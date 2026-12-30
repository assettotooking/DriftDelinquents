--[[
  GT3 LAP TIME LEADERBOARD  -  CSP online script for AssettoServer
  Fastest laps for each track, shared through a Google Sheet, with a small panel that shows
  the track record, your PB and your last lap, and a banner when you set a new PB or record.
  Same look as gt3_track_vote.lua.

  Hover the panel with the mouse for the LEADERBOARD, MOVE and HIDE buttons.

  KEYS (each player, in game)
    Ctrl + K         open / close the leaderboard
    Ctrl + D         show / hide the panel
    Ctrl + B         move mode: drag with the mouse, arrow keys nudge,
                     Shift + arrow keys resize, Ctrl + B again to lock.
                     The spot and size are saved on the player's PC.

  HOW TO ADD IT
    In cfg/csp_extra_options.ini:

      [SCRIPT_GT3BOARD]
      SCRIPT = "https://raw.githubusercontent.com/assettotooking/DriftDelinquents/main/gt3_leaderboard.lua"
      leaderboardUrl = "https://script.google.com/macros/s/.../exec"

    leaderboardUrl comes from gt3_leaderboard.gs (the setup steps are at the top of that
    file). Without it your own PBs still work, there is just no shared leaderboard.
    Anything in CONFIG below can be overridden in that section by the same name.
]]

---------------------------------------------------------------------
-- Config
---------------------------------------------------------------------
local CONFIG = ac.configValues({
  leaderboardUrl  = '',     -- web app link from gt3_leaderboard.gs
  boardName       = 'gt3',  -- server with other cars? Give it another name AND its own sheet, so times don't mix

  -- Resetting the leaderboard: raise the number (on every server), restart, then clear the
  -- column in the Google Sheet. Without this the players' games would send their old times again.
  timeSeason      = 1,      -- fastest laps
  lapSeason       = 1,      -- total laps

  -- Which laps count. Laps with a cut never count as a PB, only towards the total laps.
  minLapSeconds   = 20,     -- quicker laps are ignored
  maxAverageKmh   = 300,    -- laps with a higher average speed are ignored (Monza in a GT3 is about 195)

  -- Look
  posX            = 0.02,   -- default position, as a fraction of the free screen space (0 = left, 1 = right)
  posY            = 0.04,   -- (0 = top, 1 = bottom)
  scale           = 1,      -- default size
  bannerY         = 0.2,    -- height of the PB banner on the screen (0 = top)
  bannerSeconds   = 8,      -- how long it stays
  accentColor     = rgbm(0.84, 0, 0.11, 1),       -- racing red
  panelColor      = rgbm(0.045, 0.05, 0.06, 0.94), -- dark background
  recordColor     = rgbm(0.62, 0.16, 0.95, 1),    -- track record, purple
  pbColor         = rgbm(0.05, 0.66, 0.3, 1),     -- personal best, green
  fontZip         = 'https://raw.githubusercontent.com/assettotooking/DriftDelinquents/main/gt3_vote_assets.zip',
})

local WHITE, GREY = rgbm(1, 1, 1, 1), rgbm(0.68, 0.7, 0.74, 1)
local ROW, ROW_HOVER = rgbm(0.13, 0.14, 0.16, 1), rgbm(0.24, 0.25, 0.28, 1)
local RED = rgbm(1, 0.33, 0.28, 1)

local frameTime = 0
local boardOpen = false

---------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

local function mix(a, b, k)
  return rgbm(a.r + (b.r - a.r) * k, a.g + (b.g - a.g) * k, a.b + (b.b - a.b) * k, a.mult + (b.mult - a.mult) * k)
end

local function faded(c, alpha) return rgbm(c.r, c.g, c.b, c.mult * alpha) end

local function lapText(ms) -- 108231 -> 1:48.231
  if not ms or ms <= 0 then return '-:--.---' end
  ms = math.floor(ms)
  return string.format('%d:%02d.%03d', math.floor(ms / 60000), math.floor(ms / 1000) % 60, ms % 1000)
end

local function gapText(ms) -- -312 -> -0.312
  local sign = ms < 0 and '-' or '+'
  ms = math.abs(math.floor(ms))
  if ms >= 60000 then return sign .. lapText(ms) end
  return string.format('%s%d.%03d', sign, math.floor(ms / 1000), ms % 1000)
end

-- capitals, including accented letters that Lua's own upper() skips
local ACCENTS = { ['ä']='Ä', ['ö']='Ö', ['ü']='Ü', ['é']='É', ['è']='È', ['ê']='Ê', ['á']='Á', ['à']='À', ['ã']='Ã',
  ['ó']='Ó', ['ô']='Ô', ['í']='Í', ['ú']='Ú', ['ñ']='Ñ', ['ç']='Ç' }
local function capitals(str)
  for small, big in pairs(ACCENTS) do str = str:gsub(small, big) end
  return str:upper()
end

local keyLatch = {}
local function justPressed(id, isDown)
  local pressed = isDown and not keyLatch[id]
  keyLatch[id] = isDown
  return pressed
end

---------------------------------------------------------------------
-- Fonts (same zip as the track vote)
---------------------------------------------------------------------
local wide, plain = 'Arial', 'Arial' -- until the zip has downloaded
web.loadRemoteAssets(CONFIG.fontZip, function(err, folder)
  if err or not folder then
    ac.warn('[GT3 Board] font download failed: ' .. tostring(err))
    return
  end
  wide = 'Michroma:' .. folder
  plain = 'Barlow:' .. folder .. ';Weight=Bold'
end)

---------------------------------------------------------------------
-- Saved on the player's PC: position, size, PB for this track, player id
---------------------------------------------------------------------
local TRACK_ID = ac.getTrackFullID('_'):match('([^/\\]+)$') or 'unknown'
local TRACK_NAME = ac.getTrackName()
if not TRACK_NAME or TRACK_NAME == '' then TRACK_NAME = TRACK_ID end

local KEY = (CONFIG.boardName .. '_' .. TRACK_ID):gsub('[^%w]', '_'):sub(1, 60)
local function season(n) return n > 1 and string.format('_s%d', n) or '' end
local PB = 'lap_' .. KEY .. season(CONFIG.timeSeason)
local PB_CAR = 'lapcar_' .. KEY .. season(CONFIG.timeSeason)
local LAPS = 'lapcount_' .. KEY .. season(CONFIG.lapSeason)

local defaults = {
  gt3X = -1, gt3Y = -1, gt3Scale = -1, playerId = '',
  [PB] = 0, [PB_CAR] = '', [LAPS] = 0, -- PB in milliseconds, 0 = none yet
}

-- All our servers share one save spot, so a player is the same person on each of them
-- (needs CSP 0.2.4, older ones keep it per server).
pcall(function() ac.storageSetPath('drift_delinquents') end)
local opened, store = pcall(function()
  local st = ac.storage(defaults)
  assert(type(st.gt3X) == 'number' and type(st[PB]) == 'number')
  return st
end)
-- if storage is not available, a plain table keeps everything working until you leave
if not opened then store = table.clone(defaults) end

-- Each PC gets its own random id. It only tells the sheet which rows belong to the same
-- player, also after a name change.
if #tostring(store.playerId or '') < 8 then
  pcall(function() math.randomseed(math.randomKey()) end)
  local hash = 5381
  for ch in tostring(ac.getDriverName(0)):gmatch('.') do hash = (hash * 33 + ch:byte()) % 4294967296 end
  store.playerId = string.format('%08x%08x%06x', hash, os.time() % 4294967296, math.random(0, 16777215))
end

---------------------------------------------------------------------
-- Leaderboard: every request sends your PB and lap count for this track, and gets back
-- the board you are looking at plus the record and your place on this track.
---------------------------------------------------------------------
local board = {
  view = TRACK_ID,        -- track being looked at
  tab = 'times',          -- 'times' or 'laps'
  data = {},              -- track id -> { times = rows, laps = rows }
  tracks = { { id = TRACK_ID, name = TRACK_NAME } },
  home = nil,             -- this track: { rank = your place, best = the record }
  error = nil,
  scroll = 0,
}
local banner = nil        -- { ms, old, record, rank, age } while it is on screen
local syncIn = nil        -- seconds until the next request, nil = none planned
local syncBusy = false
local syncFails = 0

local function planSync(delay)
  if CONFIG.leaderboardUrl == '' then return end
  if not syncIn or syncIn > delay then syncIn = delay end
end

local function onReply(sentLap, err, response)
  syncBusy = false
  local ok, reply = false, nil
  if not err and response and response.body then ok, reply = pcall(JSON.parse, response.body) end
  if not ok or type(reply) ~= 'table' or not reply.ok then
    syncFails = syncFails + 1
    board.error = 'Leaderboard not reachable, trying again'
    ac.warn('[GT3 Board] leaderboard: ' .. tostring(err or (type(reply) == 'table' and reply.error) or 'unexpected reply'))
    planSync(math.min(300, 15 * 2 ^ syncFails))
    return
  end
  syncFails, board.error = 0, nil
  board.data[reply.track] = { times = reply.times or {}, laps = reply.laps or {} }

  -- an answer to a request from before your newest PB is already out of date
  if type(reply.home) == 'table' and sentLap == store[PB] then
    board.home = reply.home
    if banner and banner.ms == sentLap and (reply.home.rank or 0) > 0 then
      banner.rank = reply.home.rank
      banner.record = banner.rank == 1
    end
  end

  local tracks, here = {}, false
  for _, t in ipairs(reply.tracks or {}) do
    if t.id == TRACK_ID then here = true end
    tracks[#tracks + 1] = { id = t.id, name = tostring(t.name) }
  end
  if not here then table.insert(tracks, 1, { id = TRACK_ID, name = TRACK_NAME }) end
  board.tracks = tracks
end

local function sync()
  syncIn, syncBusy = nil, true
  local lap = store[PB]
  local q = {
    track = TRACK_ID, trackName = TRACK_NAME, view = board.view,
    id = store.playerId, name = ac.getDriverName(0),
    lap = string.format('%d', lap), car = store[PB_CAR],
    laps = string.format('%d', store[LAPS]),
  }
  local parts = {}
  for k, v in pairs(q) do parts[#parts + 1] = k .. '=' .. tostring(v):urlEncode() end
  web.get(CONFIG.leaderboardUrl .. '?' .. table.concat(parts, '&'), function(err, response)
    onReply(lap, err, response)
  end)
end

local function updateSync(dt)
  if boardOpen then planSync(45) end -- keeps the open board fresh
  if not syncIn then return end
  syncIn = syncIn - dt
  if syncIn <= 0 and not syncBusy then sync() end
end

planSync(5 + math.random() * 10) -- spread out, everyone joins at once after a map switch

---------------------------------------------------------------------
-- Laps
---------------------------------------------------------------------
local lastLap = nil -- { ms, valid, gap = compared to the PB it had to beat }

local function finishLap(ms, valid)
  if ms < CONFIG.minLapSeconds * 1000 then return end
  local length = ac.getSim().trackLengthM or 0
  if length / ms * 3600 > CONFIG.maxAverageKmh then return end

  store[LAPS] = store[LAPS] + 1
  local old = store[PB]
  lastLap = { ms = ms, valid = valid, gap = old > 0 and ms - old or nil }
  if not valid or (old > 0 and ms >= old) then
    planSync(2 + math.random() * 5)
    return
  end

  store[PB], store[PB_CAR] = ms, ac.getCarName(0)
  local home, record = board.home, false
  if home and (not home.best or ms < home.best.v) then -- fastest of everybody
    record = true
    board.home = { rank = 1, best = { n = ac.getDriverName(0), v = ms } }
  end
  banner = { ms = ms, old = old, record = record, rank = record and 1 or nil, age = 0 }
  planSync(0.3 + math.random())
end

-- The game raises the lap count first and fills in the time and the cuts a moment later.
local lapsSeen, timeSeen, lapWait, settled = nil, 0, nil, 0

local function updateLaps(car, dt)
  local ms = car.previousLapTimeMs
  if not lapsSeen or car.lapCount < lapsSeen then -- just joined, or a new session
    lapsSeen, timeSeen, lapWait = car.lapCount, ms, nil
    return
  end
  if car.lapCount > lapsSeen then lapsSeen, lapWait, settled = car.lapCount, 3, 0 end
  if not lapWait then return end

  lapWait = lapWait - dt
  if ms > 0 and ms ~= timeSeen then
    settled = settled + dt
    if settled < 0.5 then return end
    lapWait, timeSeen = nil, ms
    finishLap(ms, car.isLastLapValid and car.lastLapCutsCount == 0)
  elseif lapWait <= 0 then
    lapWait = nil -- no new time came in
  end
end

---------------------------------------------------------------------
-- Moving and resizing the panel
---------------------------------------------------------------------
local PANEL_W, PANEL_H, BAR_H = 380, 142, 40 -- unscaled
local SCALE_MIN, SCALE_MAX = 0.5, 3
local uiScale = clamp(store.gt3Scale > 0 and store.gt3Scale or CONFIG.scale, SCALE_MIN, SCALE_MAX)
local uiPos = nil -- set on the first frame, when the screen size is known
local uiVisible, uiMoveMode, uiHovered = true, false, false
local grab, onButtonPress, nudgeHold, unsaved = nil, false, 0, false
local hiddenHint = 0 -- seconds left of the reminder how to get the panel back

local function setVisible(visible)
  uiVisible, uiMoveMode = visible, false
  hiddenHint = visible and 0 or 5
end

local function openBoard(open)
  boardOpen = open
  if open then
    uiMoveMode = false -- clicks on the board would drag the panel along
    board.view, board.scroll = TRACK_ID, 0
    planSync(0)
  end
end

-- The buttons sit under the panel, or above it when it is at the bottom of the screen.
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
    uiPos = store.gt3X >= 0 and vec2(store.gt3X, store.gt3Y)
      or vec2(CONFIG.posX * math.max(0, screen.x - PANEL_W * uiScale), CONFIG.posY * math.max(0, screen.y - PANEL_H * uiScale))
  end

  local mouse = ui.mousePos()
  local onPanel = inside(mouse, uiPos, vec2(PANEL_W * uiScale, PANEL_H * uiScale))
  local onButtons = (uiHovered or uiMoveMode) and inside(mouse, buttonBar())
  uiHovered = uiVisible and (onPanel or onButtons or uiMoveMode)

  local moving = false
  if uiMoveMode then
    if not ui.mouseDown(ui.MouseButton.Left) then
      grab, onButtonPress = nil, false
    elseif onButtonPress or (not grab and onButtons) then
      onButtonPress = true -- pressing LOCK must not drag the panel
    else
      if not grab then -- clicking next to the panel pulls it to the cursor
        grab = onPanel and mouse - uiPos or vec2(PANEL_W * uiScale / 2, PANEL_H * uiScale / 2)
      end
      uiPos = mouse - grab
      moving = true
    end

    local K = ac.KeyIndex
    local ax = (ac.isKeyDown(K.Right) and 1 or 0) - (ac.isKeyDown(K.Left) and 1 or 0)
    local ay = (ac.isKeyDown(K.Down) and 1 or 0) - (ac.isKeyDown(K.Up) and 1 or 0)
    if ax == 0 and ay == 0 then
      nudgeHold = 0
    else
      moving = true
      if ac.isKeyDown(K.Shift) then
        uiScale = clamp(uiScale + (ax - ay) * 0.6 * dt, SCALE_MIN, SCALE_MAX)
      else
        nudgeHold = nudgeHold + dt
        local speed = 150 + 650 * math.min(1, nudgeHold / 1.5)
        uiPos = uiPos + vec2(ax * speed * dt, ay * speed * dt)
      end
    end
  else
    grab = nil
  end

  uiPos = vec2(clamp(uiPos.x, 0, math.max(0, screen.x - PANEL_W * uiScale)),
               clamp(uiPos.y, 0, math.max(0, screen.y - PANEL_H * uiScale)))

  -- saved as soon as you let go, so it is kept even if you leave without locking it
  if moving then
    unsaved = true
  elseif unsaved then
    unsaved = false
    store.gt3X, store.gt3Y = math.floor(uiPos.x + 0.5), math.floor(uiPos.y + 0.5)
    store.gt3Scale = math.floor(uiScale * 100 + 0.5) / 100
  end
end

---------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------
-- text centred on y. align: 0 left, 0.5 centre, 1 right. Shrinks to fit maxWidth. Returns its width.
local function text(font, str, size, x, y, align, maxWidth, color)
  ui.pushDWriteFont(font)
  local m = ui.measureDWriteText(str, size)
  if m.x > maxWidth then
    size = size * maxWidth / m.x
    m = ui.measureDWriteText(str, size)
  end
  ui.dwriteDrawText(str, size, vec2(x - m.x * align, y - m.y / 2), color)
  ui.popDWriteFont()
  return m.x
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
local function chequers(x, y, cell, cols, rows, lean, alpha)
  for r = 0, rows - 1 do
    for c = 0, cols - 1 do
      local shift = lean * (rows - 1 - r) / rows
      local color = (r + c) % 2 == 0 and WHITE or rgbm(0.02, 0.02, 0.02, 1)
      slanted(x + c * cell + shift, y + r * cell, cell, cell, lean / rows, faded(color, alpha or 1))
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

-- The panel: track record, your PB, last lap
local function drawPanel()
  local s = uiScale
  local w, h = PANEL_W * s, PANEL_H * s
  ui.transparentWindow('gt3Panel', uiPos, vec2(w, h), true, false, function()
    ui.drawRectFilled(vec2(0, 0), vec2(w, h), CONFIG.panelColor)
    ui.drawRectFilled(vec2(0, 0), vec2(w, 34 * s), CONFIG.accentColor)
    chequers(0, 0, 8.5 * s, 2, 4, 8 * s)
    text(wide, 'FASTEST LAP', 14 * s, 36 * s, 17 * s, 0, 140 * s, WHITE)
    text(plain, capitals(TRACK_NAME), 14 * s, w - 12 * s, 17 * s, 1, 178 * s, WHITE)

    local home, pb = board.home, store[PB]
    local best = home and home.best
    local function row(i, color, label, note, noteColor, time, timeColor)
      local y = (52 + (i - 1) * 34) * s
      ui.drawRectFilled(vec2(0, y - 14 * s), vec2(5 * s, y + 14 * s), color)
      text(plain, label, 16 * s, 16 * s, y, 0, 66 * s, GREY)
      text(plain, note, 16 * s, 88 * s, y, 0, 148 * s, noteColor)
      text(wide, time, 18 * s, w - 12 * s, y, 1, 126 * s, timeColor)
    end

    row(1, CONFIG.recordColor, 'RECORD', best and tostring(best.n) or '', WHITE, lapText(best and best.v), WHITE)

    local note = ''
    if home and (home.rank or 0) > 0 and pb > 0 then
      note = 'P' .. string.format('%d', home.rank)
      if best and pb > best.v then note = note .. '   ' .. gapText(pb - best.v) end
    end
    row(2, CONFIG.pbColor, 'PB', note, WHITE, lapText(pb), WHITE)

    if not lastLap then
      row(3, GREY, 'LAST', '', WHITE, lapText(0), GREY)
    elseif not lastLap.valid then
      row(3, RED, 'LAST', 'CUT, NOT COUNTED', RED, lapText(lastLap.ms), GREY)
    else
      local gap = lastLap.gap
      local faster = not gap or gap < 0
      row(3, faster and CONFIG.pbColor or GREY, 'LAST', gap and gapText(gap) or 'NEW PB',
        faster and mix(CONFIG.pbColor, WHITE, 0.35) or GREY, lapText(lastLap.ms), WHITE)
    end

    if uiMoveMode then
      ui.drawRectFilled(vec2(0, 34 * s), vec2(w, h), rgbm(0, 0, 0, 0.8))
      text(plain, 'DRAG OR ARROW KEYS TO MOVE', 18 * s, w / 2, 74 * s, 0.5, w * 0.92, WHITE)
      text(plain, 'SHIFT + ARROW KEYS TO RESIZE', 18 * s, w / 2, 100 * s, 0.5, w * 0.92, WHITE)
    end
  end)
end

-- LEADERBOARD / MOVE / HIDE, shown while the mouse is on the panel
local function drawButtons()
  local s = uiScale
  local pos, size = buttonBar()
  ui.transparentWindow('gt3PanelButtons', pos, size, true, true, function()
    ui.drawRectFilled(vec2(0, 0), size, CONFIG.panelColor)
    if button('gt3Board', 'LEADERBOARD', 12 * s, 8 * s, 5 * s, 168 * s, 30 * s, CONFIG.accentColor, s) then openBoard(not boardOpen) end
    if button('gt3Move', uiMoveMode and 'LOCK' or 'MOVE', 12 * s, 182 * s, 5 * s, 92 * s, 30 * s, ROW, s) then uiMoveMode = not uiMoveMode end
    if button('gt3Hide', 'HIDE', 12 * s, 280 * s, 5 * s, 92 * s, 30 * s, ROW, s) then setVisible(false) end
  end)
end

---------------------------------------------------------------------
-- The PB / track record banner: wipes in, stays, wipes out
---------------------------------------------------------------------
local BANNER_W, BANNER_H = 700, 118

local function drawBanner()
  local screen = ac.getUI().windowSize
  local s = math.min(1, screen.x * 0.92 / BANNER_W)
  local w, h = BANNER_W * s, BANNER_H * s
  local open = math.min(clamp(banner.age / 0.45, 0, 1), clamp((CONFIG.bannerSeconds - banner.age) / 0.35, 0, 1))
  open = 1 - (1 - open) ^ 3 -- quick at first, then easing out
  local color = banner.record and CONFIG.recordColor or CONFIG.pbColor
  -- a short white flash as the time lands
  local flash = clamp(1 - math.abs(banner.age - 0.45) / 0.3, 0, 1)

  ui.transparentWindow('gt3Banner', vec2((screen.x - w) / 2, screen.y * CONFIG.bannerY), vec2(w, h), true, false, function()
    local half = w * open / 2
    ui.pushClipRect(vec2(w / 2 - half, 0), vec2(w / 2 + half, h))
    local lean = 24 * s
    slanted(0, 0, w - lean, 84 * s, lean, CONFIG.panelColor)
    slanted(0, 0, 330 * s, 84 * s, lean, mix(color, WHITE, flash * 0.6))
    chequers(0, 0, 21 * s, 2, 4, lean)
    text(plain, banner.record and 'FASTEST LAP' or 'NEW', 18 * s, 76 * s, 24 * s, 0, 240 * s, WHITE)
    text(wide, banner.record and 'TRACK RECORD' or 'PERSONAL BEST', 25 * s, 70 * s, 53 * s, 0, 252 * s, WHITE)
    text(wide, lapText(banner.ms), 41 * s, 506 * s, 42 * s, 0.5, 290 * s, WHITE)

    -- under it: what you gained, and your place once the sheet has answered
    slanted(0, 88 * s, w - lean, 30 * s, 8 * s, faded(CONFIG.panelColor, 0.85))
    local gain = banner.old > 0 and gapText(banner.ms - banner.old) .. ' ON YOUR OLD PB' or 'YOUR FIRST LAP TIME HERE'
    text(plain, gain, 18 * s, 24 * s, 103 * s, 0, 330 * s, mix(CONFIG.pbColor, WHITE, 0.5))
    if banner.rank then
      text(plain, string.format('P%d ON THE LEADERBOARD', banner.rank), 18 * s, w - 40 * s, 103 * s, 1, 290 * s, WHITE)
    end
    ui.popClipRect()
  end)
end

---------------------------------------------------------------------
-- The leaderboard window
---------------------------------------------------------------------
local BOARD_W, BOARD_H, ROW_H, ROWS = 900, 676, 42, 10

local function switchTrack(step)
  local at = 1
  for i, t in ipairs(board.tracks) do if t.id == board.view then at = i end end
  board.view = board.tracks[(at - 1 + step) % #board.tracks + 1].id
  board.scroll = 0
  planSync(0.3)
end

local function drawRow(rank, row, first, y, w, s)
  local times = board.tab == 'times'
  local x, h, lean = 28 * s, (ROW_H - 6) * s, 9 * s
  slanted(x, y, w - 2 * x - lean, h, lean, row.me and mix(ROW, CONFIG.accentColor, 0.45) or ROW)
  slanted(x, y, 58 * s, h, lean, rank == 1 and CONFIG.recordColor or rank <= 3 and CONFIG.accentColor or ROW_HOVER)
  local mid = y + h / 2
  text(wide, tostring(rank), 17 * s, x + 33 * s, mid, 0.5, 46 * s, WHITE)
  text(plain, tostring(row.n), 21 * s, x + 82 * s, mid, 0, 226 * s, WHITE)
  if times then
    text(plain, tostring(row.c or ''), 16 * s, x + 322 * s, mid, 0, 240 * s, GREY)
    if rank > 1 then text(plain, gapText(row.v - first), 17 * s, w - 206 * s, mid, 1, 90 * s, GREY) end
    text(wide, lapText(row.v), 20 * s, w - 52 * s, mid, 1, 142 * s, WHITE)
  else
    text(wide, string.format('%d', row.v), 20 * s, w - 52 * s, mid, 1, 142 * s, WHITE)
  end
end

local function drawBoard()
  local screen = ac.getUI().windowSize
  local s = math.min(1, screen.x * 0.95 / BOARD_W, screen.y * 0.92 / BOARD_H)
  local w, h = BOARD_W * s, BOARD_H * s
  local red = CONFIG.accentColor

  ui.transparentWindow('gt3Leaderboard', vec2((screen.x - w) / 2, (screen.y - h) / 2), vec2(w, h), true, true, function()
    ui.drawRectFilled(vec2(0, 0), vec2(w, h), CONFIG.panelColor)
    ui.drawRectFilled(vec2(0, 0), vec2(w, 5 * s), red)

    -- header with the tabs
    chequers(28 * s, 26 * s, 14 * s, 2, 4, 16 * s)
    text(wide, 'LEADERBOARD', 31 * s, 84 * s, 54 * s, 0, 380 * s, WHITE)
    local times = board.tab == 'times'
    if button('gt3Times', 'LAP TIMES', 14 * s, w - 368 * s, 36 * s, 168 * s, 38 * s, times and red or ROW, s) then
      board.tab, board.scroll = 'times', 0
    end
    if button('gt3Laps', 'MOST LAPS', 14 * s, w - 196 * s, 36 * s, 168 * s, 38 * s, times and ROW or red, s) then
      board.tab, board.scroll = 'laps', 0
    end
    times = board.tab == 'times'

    -- track, with arrows to look at the other ones
    local name = board.view
    for _, t in ipairs(board.tracks) do if t.id == board.view then name = t.name end end
    ui.drawRectFilled(vec2(28 * s, 98 * s), vec2(w - 28 * s, 138 * s), ROW)
    text(wide, capitals(name), 18 * s, w / 2, 118 * s, 0.5, w - 200 * s, WHITE)
    if #board.tracks > 1 then
      if button('gt3Prev', '<', 18 * s, 28 * s, 98 * s, 60 * s, 40 * s, ROW_HOVER, s) then switchTrack(-1) end
      if button('gt3Next', '>', 18 * s, w - 88 * s, 98 * s, 60 * s, 40 * s, ROW_HOVER, s) then switchTrack(1) end
    end

    local data = board.data[board.view]
    local rows = data and data[board.tab] or {}
    if #rows == 0 then
      local note = 'No laps yet, go set the first one'
      if CONFIG.leaderboardUrl == '' then note = 'The leaderboard is not set up yet'
      elseif not data then note = board.error or 'Loading' end
      text(plain, note, 24 * s, w / 2, 350 * s, 0.5, w * 0.9, GREY)
    end

    local maxScroll = math.max(0, #rows - ROWS)
    if ui.windowHovered() then board.scroll = board.scroll - ui.mouseWheel() * 2 end
    board.scroll = clamp(math.floor(board.scroll + 0.5), 0, maxScroll)
    for i = 1, math.min(ROWS, #rows) do
      local rank = i + board.scroll
      drawRow(rank, rows[rank], rows[1].v, (154 + (i - 1) * ROW_H) * s, w, s)
    end

    if maxScroll > 0 then -- scroll position
      local top, height = 154 * s, (ROWS * ROW_H - 6) * s
      local barH = height * ROWS / #rows
      local barY = top + (height - barH) * board.scroll / maxScroll
      ui.drawRectFilled(vec2(w - 17 * s, top), vec2(w - 12 * s, top + height), ROW)
      ui.drawRectFilled(vec2(w - 17 * s, barY), vec2(w - 12 * s, barY + barH), red)
    end

    -- footer: you, on the track you are looking at
    local footY = 630 * s
    local mine, rank = nil, nil
    for i, r in ipairs(rows) do if r.me then mine, rank = r.v, i end end
    if mine then
      local value = times and lapText(mine) or string.format('%d laps', mine)
      text(plain, string.format('You:  P%d   %s', rank, value), 20 * s, 32 * s, footY, 0, w * 0.6, WHITE)
    elseif #rows > 0 then
      text(plain, times and 'You have no lap time here yet' or 'You have no laps here yet', 20 * s, 32 * s, footY, 0, w * 0.6, GREY)
    end
    if button('gt3Close', 'CLOSE', 15 * s, w - 170 * s, footY - 20 * s, 142 * s, 40 * s, ROW, s) then openBoard(false) end
  end)
end

---------------------------------------------------------------------
-- CSP callbacks
---------------------------------------------------------------------
local function updateKeys()
  if ac.getUI().wantCaptureKeyboard then return end -- typing in chat
  local K = ac.KeyIndex
  local ctrl = ac.isKeyDown(K.Control)
  if justPressed('board', ctrl and ac.isKeyDown(K.K)) then openBoard(not boardOpen) end
  if justPressed('hide', ctrl and ac.isKeyDown(K.D)) then setVisible(not uiVisible) end
  if justPressed('move', ctrl and ac.isKeyDown(K.B)) and uiVisible then uiMoveMode = not uiMoveMode end
end

function script.update(dt)
  frameTime = dt
  updateKeys()
  updateLaps(ac.getCar(0), dt)
  updateSync(dt)
  if banner then
    banner.age = banner.age + dt
    if banner.age >= CONFIG.bannerSeconds then banner = nil end
  end
end

function script.drawUI()
  updateMove(ac.getUI().dt)
  if uiVisible then
    drawPanel()
    if uiHovered then drawButtons() end
  elseif hiddenHint > 0 then
    hiddenHint = hiddenHint - ac.getUI().dt
    local s = uiScale
    ui.transparentWindow('gt3Hidden', uiPos, vec2(PANEL_W * s, 34 * s), true, false, function()
      ui.drawRectFilled(vec2(0, 0), vec2(PANEL_W * s, 34 * s), CONFIG.panelColor)
      text(plain, 'CTRL + D TO SHOW THE LAP TIMES AGAIN', 16 * s, PANEL_W * s / 2, 17 * s, 0.5, PANEL_W * s * 0.94, WHITE)
    end)
  end
  if banner then drawBanner() end
  if boardOpen then drawBoard() end
end
