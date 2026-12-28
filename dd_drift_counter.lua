--[[
  DD DRIFT COUNTER  -  CSP online script for AssettoServer
  Drift counter + leaderboard (best drift and total laps, for each track).
  Scoring is carried over from "Drift Delinquents Drift Points" by YTTH.
  Lettering is the same as gothic_timer.lua.

  Hover the counter with the mouse for the LEADERBOARD, MOVE and HIDE buttons.

  KEYS (each player, in game)
    Ctrl + K         open / close the leaderboard
    Ctrl + D         show / hide the counter
    Ctrl + B         move mode: drag with the mouse, arrow keys nudge,
                     Shift + arrow keys resize, Ctrl + B again to lock.
                     The spot and size are saved on the player's PC.
    M                PB sound on / off
    Delete           re-orient the car (when almost stopped)

  HOW TO ADD IT
    In cfg/csp_extra_options.ini (and remove the old drift counter's section):

      [SCRIPT_DDDRIFT]
      SCRIPT = "https://raw.githubusercontent.com/assettotooking/DriftDelinquents/main/dd_drift_counter.lua"
      leaderboardUrl = "https://script.google.com/macros/s/.../exec"

    leaderboardUrl comes from dd_leaderboard.gs (the setup steps are at the top of that
    file). Without it the counter still works, there is just no shared leaderboard.
    Anything in CONFIG below can be overridden in that section by the same name.
]]

---------------------------------------------------------------------
-- Config
---------------------------------------------------------------------
local CONFIG = ac.configValues({
  leaderboardUrl          = '',    -- web app link from dd_leaderboard.gs

  -- Resetting the leaderboard: raise the number (on every server), restart, then clear the
  -- column in the Google Sheet. Without this the players' games would send their old scores again.
  driftSeason             = 1,     -- best drifts
  lapSeason               = 1,     -- total laps

  -- Look
  posX                    = 0.02,  -- default position, as a fraction of the free screen space (0 = left, 1 = right)
  posY                    = 0.04,  -- (0 = top, 1 = bottom)
  scale                   = 1,     -- default size
  shakeMaxPoints          = 50000, -- points at which DRIFTING / TANDEM shakes the hardest
  shakeSpeed              = 1,     -- 0.5 = half as fast, 1.5 = faster
  shakeStrength           = 1,     -- 0 = no shake, 2 = twice as wild
  overlap                 = 0.2,   -- how far the numbers slide over each other, same as the timer
  multiplierDrop          = 20,    -- how far the multiplier sits below the middle of the points (0 = middle, -20 = higher)
  textColor               = rgbm(0.65, 0.01, 0.96, 1), -- DRIFTING and the points, logo purple
  tandemColor             = rgbm(0.54, 0.81, 0.94, 1), -- TANDEM and LEADER, baby blue
  trainColorSeconds       = 0.5,   -- DRIFT TRAIN switches between textColor and tandemColor this often
  idleDarken              = 0.4,   -- how much darker the counter is when you are not drifting (0 = same as drifting, 1 = black)
  highlightColor          = rgbm(0.86, 0.66, 1, 1),    -- NEW PB, hovered buttons and the leaderboard's top 3
  labelColor              = rgbm(0.45, 0.8, 1, 1),     -- multiplier and small text, light blue
  fontZip                 = 'https://raw.githubusercontent.com/assettotooking/DriftDelinquents/main/gothic_timer_assets.zip',

  -- Scoring (same values as the old counter)
  startSpeed              = 40,    -- km/h you have to reach once before scoring starts
  requiredSpeed           = 25,    -- km/h; below this the slow timer runs
  slowGraceSeconds        = 3,     -- seconds below requiredSpeed before the drift is cancelled
  scoreScale              = 0.1,   -- multiplier on the points (0.5 = half)
  transitionsPerMultiplier = 3,    -- transitions needed for every extra 1x (1 = every transition, like the game)
  maxMultiplier           = 50,    -- the multiplier, and what it pays, stops growing here
  reorientMaxSpeed        = 15,    -- km/h

  -- Zones: wheels outside the allowed area
  oneWheelGraceSeconds    = 1.5,   -- one wheel outside is tolerated this long (recovers when back inside)
  multiWheelGraceSeconds  = 0.3,   -- two or more wheels outside are tolerated this long

  -- Collisions
  collisionsInterrupt     = false, -- false = hitting something never ends your drift
  bankScoreOnCrash        = false, -- (only if collisionsInterrupt) true = a crash still counts towards your PB
  collisionBridgeSeconds  = 1.5,   -- (when false) hold points and streak this long if a hit breaks the game's drift detection
  collisionLockoutSeconds = 2,     -- (when true) no scoring for this long after a collision

  -- Airtime (estimated from the car's vertical acceleration)
  airtimeMinSeconds       = 0.25,  -- free-fall needed before it counts as airtime
  airtimeGravityThreshold = 6,     -- m/s^2 of downward acceleration that counts as free-fall
  airtimePenaltyPerSecond = 0,     -- fraction of your score lost per second in the air
  airtimeCancelSeconds    = 2.5,   -- this long in the air throws the drift away (0 = never)

  -- Tandem: another driver sliding alongside you
  tandemDistance          = 6,     -- m; 0 = never show TANDEM
  tandemMinAngle          = 15,    -- degrees of slip for the other car to count as sliding
  tandemMinSpeed          = 30,    -- km/h
  trainMinCars            = 4,     -- this many cars together (you included) is a DRIFT TRAIN
  tandemGraceSeconds      = 2.0,   -- TANDEM sticks this long after the other car drops out

  -- Laps
  minLapSeconds           = 10,    -- quicker laps are not counted, so nobody can farm the finish line

  -- Sound played when you set a new PB
  soundOnByDefault        = false,
  pbSoundUrl              = 'https://drive.google.com/uc?export=download&id=1bVy43H8-qutb86P16NUCYqFJYSruLT65', -- drift_king_01.mp3
  pbSoundVolume           = 0.25,
})

---------------------------------------------------------------------
-- State
---------------------------------------------------------------------
local PANEL_W, PANEL_H = 380, 164 -- unscaled; the UI scale is applied when drawing
local BAR_H = 48                 -- height of the hover buttons
local MSG_H = 170                 -- room for the messages under the counter

local WHITE = rgbm(1, 1, 1, 1)
local BLACK = rgbm(0, 0, 0, 1)
local RED   = rgbm(1, 0.3, 0.2, 1) -- same red as the timer's warning
local GREY  = rgbm(0.8, 0.8, 0.85, 1)

local uptime = 0
local started = false -- becomes true once startSpeed has been reached

local driftPoints, driftCombo = 0, 1
local wasDrifting = false
local shownPoints = 0       -- rolling number on screen
local result = nil          -- { word, points, combo, left, color } shown for a moment after a drift

local slowTimer, slowWarned = 0, false
local outsideTimer = 0
local collisionTimer, lastCollisionTime = 0, -math.huge
local comboOffset, lastCounter = 0, 1 -- keeps your streak if the game resets its own combo after a hit
local airTimer, prevVy = 0, nil
local tandemTimer, trainTimer, leading = 0, 0, false

local warning = nil         -- short text shown under the points, e.g. "WHEEL OUT"
local pbFlash = 0
local idleFade = 1          -- the idle look fades in after a drift
local uiVisible, uiMoveMode, uiHovered = true, false, false
local soundEnabled = CONFIG.soundOnByDefault
local boardOpen = false

---------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

local function faded(c, alpha) return rgbm(c.r, c.g, c.b, c.mult * alpha) end

local function mix(a, b, k)
  return rgbm(a.r + (b.r - a.r) * k, a.g + (b.g - a.g) * k, a.b + (b.b - a.b) * k, 1)
end

local function formatInt(n)
  local s = tostring(math.floor(n)):reverse():gsub('(%d%d%d)', '%1,'):reverse()
  return (s:gsub('^,', ''))
end

local keyLatch = {}
local function justPressed(id, isDown)
  local pressed = isDown and not keyLatch[id]
  keyLatch[id] = isDown
  return pressed
end

---------------------------------------------------------------------
-- Fonts (same zip as the timer)
---------------------------------------------------------------------
local bigFont, smallFont = nil, nil -- nil until the zip has downloaded

web.loadRemoteAssets(CONFIG.fontZip, function(err, folder)
  if err or not folder then
    ac.warn('[DD Drift] font download failed: ' .. tostring(err))
    return
  end
  bigFont, smallFont = 'DD Timer:' .. folder, 'New Rocker:' .. folder
end)

local function withFont(font, fn)
  ui.pushDWriteFont(font or 'Impact')
  fn()
  ui.popDWriteFont()
end

---------------------------------------------------------------------
-- Saved on the player's PC: position, size, PBs for this track, player id
---------------------------------------------------------------------
local TRACK_ID = ac.getTrackFullID('_'):match('([^/\\]+)$') or 'unknown'
local TRACK_NAME = ac.getTrackName()
if not TRACK_NAME or TRACK_NAME == '' then TRACK_NAME = TRACK_ID end

local KEY = (TRACK_ID:gsub('[^%w]', '_')):sub(1, 60)
local function season(n) return n > 1 and string.format('_s%d', n) or '' end
local PB, PB_CAR = 'pb_' .. KEY .. season(CONFIG.driftSeason), 'pbcar_' .. KEY .. season(CONFIG.driftSeason)
local LAPS = 'laps_' .. KEY .. season(CONFIG.lapSeason)

local defaults = {
  ddX = -1, ddY = -1, ddScale = -1, playerId = '',
  posX = -1, posY = -1, scale = -1, -- where the old counter kept its spot
  [PB] = 0, [PB_CAR] = '', [LAPS] = 0,
}
local function openStorage()
  local ok, st = pcall(function()
    local st = ac.storage(defaults)
    assert(type(st.ddX) == 'number' and type(st[PB]) == 'number')
    return st
  end)
  return ok and st or nil
end

-- All servers with this script share one save spot, so a player is the same person with the
-- same laps and PBs on each of them (needs CSP 0.2.4, older ones keep it per server).
local store
do
  local before = {}
  local perServer = openStorage()
  for k, v in pairs(defaults) do before[k] = perServer and perServer[k] or v end
  pcall(function() ac.storageSetPath('drift_delinquents') end)
  -- if storage is not available, a plain table keeps everything working until you leave
  store = openStorage() or table.clone(defaults)
  -- take over what was saved before the save spot was shared
  for k, v in pairs(defaults) do
    if store[k] == v and before[k] ~= v then store[k] = before[k] end
  end
end

-- CSP scripts can't see Steam IDs, so each PC gets its own random id. It only tells
-- the sheet which rows belong to the same player, also after a name change.
if #tostring(store.playerId or '') < 8 then
  pcall(function() math.randomseed(math.randomKey()) end)
  local hash = 5381
  for ch in tostring(ac.getDriverName(0)):gmatch('.') do hash = (hash * 33 + ch:byte()) % 4294967296 end
  store.playerId = string.format('%08x%08x%06x', hash, os.time() % 4294967296, math.random(0, 16777215))
end

---------------------------------------------------------------------
-- Messages under the counter
---------------------------------------------------------------------
local messages = {}
local function addMessage(text, color)
  table.insert(messages, 1, { text = text:upper(), left = 5, color = color or GREY })
  if #messages > 4 then table.remove(messages) end
end

---------------------------------------------------------------------
-- PB sound
---------------------------------------------------------------------
local pbPlayer = nil
if CONFIG.pbSoundUrl ~= '' then
  pcall(function()
    local p = ui.MediaPlayer()
    p:setSource(CONFIG.pbSoundUrl)
    p:setVolume(CONFIG.pbSoundVolume)
    p:setLooping(false)
    pbPlayer = p
  end)
end

local function playPbSound()
  if pbPlayer and soundEnabled then
    pcall(function() pbPlayer:setCurrentTime(0); pbPlayer:play() end)
  end
end

---------------------------------------------------------------------
-- Leaderboard: every request sends your best drift and lap count for this track, and
-- gets back the board of the track you are looking at.
---------------------------------------------------------------------
local board = {
  view = TRACK_ID,        -- track being looked at
  tab = 'drift',          -- 'drift' or 'laps'
  data = {},              -- track id -> { drift = rows, laps = rows }
  tracks = { { id = TRACK_ID, name = TRACK_NAME } },
  error = nil,
  scroll = 0,
}
local syncIn = nil        -- seconds until the next request, nil = none planned
local syncBusy = false
local syncFails = 0

local function planSync(delay)
  if CONFIG.leaderboardUrl == '' then return end
  if not syncIn or syncIn > delay then syncIn = delay end
end

local function onReply(err, response)
  syncBusy = false
  local ok, reply = false, nil
  if not err and response and response.body then ok, reply = pcall(JSON.parse, response.body) end
  if not ok or type(reply) ~= 'table' or not reply.ok then
    syncFails = syncFails + 1
    board.error = 'Leaderboard not reachable, trying again'
    ac.warn('[DD Drift] leaderboard: ' .. tostring(err or (type(reply) == 'table' and reply.error) or 'unexpected reply'))
    planSync(math.min(300, 15 * 2 ^ syncFails))
    return
  end
  syncFails, board.error = 0, nil
  board.data[reply.track] = { drift = reply.drift or {}, laps = reply.laps or {} }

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
  local q = {
    track = TRACK_ID, trackName = TRACK_NAME, view = board.view,
    id = store.playerId, name = ac.getDriverName(0),
    drift = math.floor(store[PB]), driftCar = store[PB_CAR],
    laps = math.floor(store[LAPS]),
  }
  local parts = {}
  for k, v in pairs(q) do parts[#parts + 1] = k .. '=' .. tostring(v):urlEncode() end
  web.get(CONFIG.leaderboardUrl .. '?' .. table.concat(parts, '&'), onReply)
end

local function updateSync(dt)
  if boardOpen then planSync(45) end -- keeps the open board fresh
  if not syncIn then return end
  syncIn = syncIn - dt
  if syncIn <= 0 and not syncBusy then sync() end
end

planSync(5 + math.random() * 10) -- spread out, everyone joins at once after a map switch

-- Your place in a list, nil if you are not in it.
local function findMe(rows)
  for i, row in ipairs(rows or {}) do
    if row.me then return i end
  end
end

---------------------------------------------------------------------
-- Lap counter: every finished lap counts, also with cuts or wheels off the track
---------------------------------------------------------------------
local lapsSeen, lapCheckIn = nil, nil

local function updateLaps(car, dt)
  if lapsSeen and car.lapCount > lapsSeen then lapCheckIn = 0.5 end -- let the game fill in the time first
  lapsSeen = car.lapCount
  if not lapCheckIn then return end
  lapCheckIn = lapCheckIn - dt
  if lapCheckIn > 0 then return end
  lapCheckIn = nil

  local ms = car.previousLapTimeMs
  if ms > 0 and ms < CONFIG.minLapSeconds * 1000 then return end
  store[LAPS] = store[LAPS] + 1
  planSync(2 + math.random() * 5)
end

---------------------------------------------------------------------
-- Drift lifecycle
---------------------------------------------------------------------
local function driftWord()
  if trainTimer > 0 then return 'DRIFT TRAIN' end
  if tandemTimer > 0 then return leading and 'LEADER' or 'TANDEM' end
  return 'DRIFTING'
end

-- bank = false throws the drift away, true saves it if it beats your PB
local function endDrift(bank)
  if driftPoints >= 1 then
    local isPb = bank and math.floor(driftPoints) > store[PB]
    result = {
      word = isPb and 'NEW PB' or driftWord(),
      points = driftPoints, combo = driftCombo, left = 3,
      color = not bank and RED or (isPb and CONFIG.highlightColor or CONFIG.textColor),
    }
    if isPb then
      store[PB], store[PB_CAR] = math.floor(driftPoints), ac.getCarName(0)
      pbFlash = 1
      playPbSound()
      planSync(1 + math.random() * 2)
    end
  end
  driftPoints, driftCombo, shownPoints = 0, 1, 0
  comboOffset, lastCounter = 0, 1
  wasDrifting = false
end

-- A car in the air is in free-fall, so its vertical acceleration is close to -g.
local function updateAirtime(car, dt)
  if dt < 0.002 then return false end
  local vy = car.velocity.y
  local freefall = prevVy ~= nil and (vy - prevVy) / dt < -CONFIG.airtimeGravityThreshold
  prevVy = vy
  airTimer = freefall and airTimer + dt or math.max(0, airTimer - dt * 3)
  return airTimer > CONFIG.airtimeMinSeconds
end

-- Slip angle = angle between a car's heading and the way it is actually moving.
local TANDEM_MAX_ANGLE = 110 -- beyond this the other car is spinning, not drifting

local function isSliding(car)
  local vx, vz = car.velocity.x, car.velocity.z
  if math.sqrt(vx * vx + vz * vz) < CONFIG.tandemMinSpeed / 3.6 then return false end
  local lx, lz = car.look.x, car.look.z
  local angle = math.deg(math.abs(math.atan2(lx * vz - lz * vx, lx * vx + lz * vz)))
  return angle >= CONFIG.tandemMinAngle and angle <= TANDEM_MAX_ANGLE
end

-- Close together and going the same way.
local function isAlongside(a, b)
  local dx, dz = b.position.x - a.position.x, b.position.z - a.position.z
  return dx * dx + dz * dz <= CONFIG.tandemDistance * CONFIG.tandemDistance
    and a.velocity.x * b.velocity.x + a.velocity.z * b.velocity.z > 0
end

-- Everyone you are drifting with: the cars next to you, the cars next to those, and so on.
local function findGroup(car)
  local others = {}
  for i = 1, ac.getSim().carsCount - 1 do -- car 0 is you
    local other = ac.getCar(i)
    if other and other.isConnected and isSliding(other) then others[#others + 1] = other end
  end
  local group, at = { car }, 1
  while at <= #group do
    for i = #others, 1, -1 do
      if isAlongside(group[at], others[i]) then group[#group + 1] = table.remove(others, i) end
    end
    at = at + 1
  end
  return group
end

-- How many metres the front car of the group is ahead of you, negative if you are in front.
local function gapToFront(car, group)
  local vx, vz = car.velocity.x, car.velocity.z
  local speed = math.max(0.1, math.sqrt(vx * vx + vz * vz))
  local gap = -math.huge
  for i = 2, #group do
    local p = group[i].position
    gap = math.max(gap, ((p.x - car.position.x) * vx + (p.z - car.position.z) * vz) / speed)
  end
  return gap
end

local function updateTandem(car, dt)
  if not wasDrifting or CONFIG.tandemDistance <= 0 then
    tandemTimer, trainTimer, leading = 0, 0, false
    return
  end
  local wasTandem = tandemTimer > 0
  tandemTimer, trainTimer = math.max(0, tandemTimer - dt), math.max(0, trainTimer - dt)
  local group = findGroup(car)
  if #group < 2 then return end

  tandemTimer = CONFIG.tandemGraceSeconds
  if #group >= CONFIG.trainMinCars then trainTimer = CONFIG.tandemGraceSeconds end
  -- door to door the front changes all the time, so LEADER only switches at 1 m or more
  local gap = gapToFront(car, group)
  if not wasTandem then leading = gap < 0
  elseif gap < -1 then leading = true
  elseif gap > 1 then leading = false end
end

---------------------------------------------------------------------
-- Scoring, carried over from the old counter
---------------------------------------------------------------------
local function updateDrift(car, dt)
  if car.speedKmh > CONFIG.startSpeed then started = true end
  if not started then return end

  if car.engineLifeLeft < 1 then
    endDrift(false)
    return
  end

  -- Too slow
  if car.speedKmh < CONFIG.requiredSpeed then
    slowTimer = slowTimer + dt
    if driftPoints > 0 and not slowWarned then
      slowWarned = true
      addMessage(CONFIG.slowGraceSeconds .. ' seconds until score reset!', RED)
    end
  else
    slowTimer, slowWarned = 0, false
  end

  -- Wheels outside: the timer builds up while outside and drains while inside
  local wheelsOut = car.wheelsOutside
  outsideTimer = wheelsOut > 0 and outsideTimer + dt or math.max(0, outsideTimer - dt)
  local outsideLimit = wheelsOut >= 2 and CONFIG.multiWheelGraceSeconds or CONFIG.oneWheelGraceSeconds
  local outsideViolation = wheelsOut > 0 and outsideTimer > outsideLimit

  -- Airtime
  local airborne = updateAirtime(car, dt)
  local airCancel = CONFIG.airtimeCancelSeconds > 0 and airTimer > CONFIG.airtimeCancelSeconds

  -- Collisions
  local crashed = car.collidedWith == 0
  if crashed then lastCollisionTime = uptime end
  local sinceHit = uptime - lastCollisionTime
  local interrupt = CONFIG.collisionsInterrupt
  collisionTimer = math.max(0, collisionTimer - dt)
  if interrupt and crashed and CONFIG.collisionLockoutSeconds > 0 then
    if collisionTimer == 0 then
      addMessage('Collision! No points for ' .. CONFIG.collisionLockoutSeconds .. 's', RED)
    end
    collisionTimer = CONFIG.collisionLockoutSeconds
  end

  -- Points
  local tooSlow = slowTimer > CONFIG.slowGraceSeconds
  local blocked = outsideViolation or tooSlow or airCancel or (interrupt and (crashed or collisionTimer > 0))
  local active = car.isDriftValid and not blocked
  -- a hit can make the game's drift detection drop out for a moment: hold the drift until it is back
  local holding = not interrupt and wasDrifting and not car.isDriftValid and not blocked
                  and sinceHit < CONFIG.collisionBridgeSeconds

  if active then
    if not wasDrifting then result = nil end
    wasDrifting = true
    local counter = math.max(1, car.driftComboCounter)
    if not interrupt and counter < lastCounter and sinceHit < CONFIG.collisionBridgeSeconds + 0.5 then
      comboOffset = comboOffset + (lastCounter - counter)
    end
    lastCounter = counter
    local transitions = counter + comboOffset - 1
    driftCombo = math.min(CONFIG.maxMultiplier, 1 + math.floor(transitions / math.max(1, CONFIG.transitionsPerMultiplier)))

    if airborne then
      driftPoints = driftPoints * math.max(0, 1 - CONFIG.airtimePenaltyPerSecond * dt)
    else
      -- the game's points already have its own multiplier in them, so swap that one for ours
      local multFactor = driftCombo / counter
      driftPoints = driftPoints + car.driftInstantPoints * dt * CONFIG.scoreScale * multFactor
    end
  elseif wasDrifting and not holding then
    local lost = outsideViolation or airCancel or tooSlow
    if driftPoints >= 1 then
      if outsideViolation then addMessage('Out of zone, drift lost', RED)
      elseif airCancel then addMessage('Too much airtime, drift lost', RED) end
    end
    endDrift(not lost and (not (interrupt and crashed) or CONFIG.bankScoreOnCrash))
  end

  updateTandem(car, dt)

  warning = nil
  if collisionTimer > 0 then warning = string.format('COLLISION %.1f', collisionTimer)
  elseif wasDrifting then
    if not interrupt and sinceHit < 1 then warning = 'IMPACT'
    elseif airborne then warning = 'AIRTIME'
    elseif wheelsOut > 0 then warning = wheelsOut == 1 and 'WHEEL OUT' or 'OUT OF ZONE'
    elseif slowTimer > 0 then warning = 'TOO SLOW' end
  end
end

---------------------------------------------------------------------
-- Moving and resizing the counter
---------------------------------------------------------------------
local SCALE_MIN, SCALE_MAX = 0.4, 3
local savedX, savedY, savedScale = store.ddX, store.ddY, store.ddScale
if savedX < 0 then savedX, savedY, savedScale = store.posX, store.posY, store.scale end -- first run: take over the old spot
local uiScale = clamp(savedScale > 0 and savedScale or CONFIG.scale, SCALE_MIN, SCALE_MAX)
local uiPos = nil -- set on the first frame, when the screen size is known
local grab, onButtonPress, nudgeHold, unsaved = nil, false, 0, false

-- The buttons sit under the counter, or above it when it is at the bottom of the screen.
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
  local free = vec2(math.max(0, screen.x - PANEL_W * uiScale), math.max(0, screen.y - PANEL_H * uiScale))
  if not uiPos then
    uiPos = savedX >= 0 and vec2(savedX, savedY) or vec2(CONFIG.posX * free.x, CONFIG.posY * free.y)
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
      onButtonPress = true -- pressing LOCK must not drag the counter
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
    if ax ~= 0 or ay ~= 0 then moving = true end
    if ax == 0 and ay == 0 then
      nudgeHold = 0
    elseif ac.isKeyDown(K.Shift) then
      uiScale = clamp(uiScale + (ax - ay) * 0.6 * dt, SCALE_MIN, SCALE_MAX)
    else
      nudgeHold = nudgeHold + dt
      local speed = 150 + 650 * math.min(1, nudgeHold / 1.5)
      uiPos = uiPos + vec2(ax * speed * dt, ay * speed * dt)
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
    store.ddX, store.ddY = math.floor(uiPos.x + 0.5), math.floor(uiPos.y + 0.5)
    store.ddScale = math.floor(uiScale * 100 + 0.5) / 100
  end
end

---------------------------------------------------------------------
-- Lettering
---------------------------------------------------------------------
local AROUND = { {-1,0}, {1,0}, {0,-1}, {0,1}, {-0.7,-0.7}, {0.7,-0.7}, {-0.7,0.7}, {0.7,0.7} }

local function outlined(text, size, pos, color, edge)
  local black = rgbm(0, 0, 0, color.mult)
  for _, o in ipairs(AROUND) do
    ui.dwriteDrawText(text, size, pos + vec2(o[1] * edge, o[2] * edge), black)
  end
  ui.dwriteDrawText(text, size, pos, color)
end

-- One line, shrunk if it is wider than maxWidth. align: 0 = left, 0.5 = centred, 1 = right.
local function line(font, text, size, x, centerY, align, maxWidth, color, edge)
  withFont(font, function()
    local m = ui.measureDWriteText(text, size)
    if m.x > maxWidth then
      size = size * maxWidth / m.x
      m = ui.measureDWriteText(text, size)
    end
    outlined(text, size, vec2(x - m.x * align, centerY - m.y / 2), color, edge)
  end)
end

-- Returns the x of the right end. The timer's numbers: equal slots that overlap, every other one a little lower.
local function drawNumber(text, size, centerX, centerY, maxWidth, color, edge)
  local right
  withFont(bigFont, function()
    local overlap = bigFont and clamp(CONFIG.overlap, 0, 0.4) or 0
    local digitW = ui.measureDWriteText('4', size).x * (1 - overlap)
    local commaW = ui.measureDWriteText(',', size).x
    local total = 0
    for ch in text:gmatch('.') do total = total + (ch == ',' and commaW or digitW) end
    if total > maxWidth then
      local k = maxWidth / total
      size, digitW, commaW, total = size * k, digitW * k, commaW * k, maxWidth
    end
    local x, index = centerX - total / 2, 0
    for ch in text:gmatch('.') do
      local slot = ch == ',' and commaW or digitW
      local m = ui.measureDWriteText(ch, size)
      local drop = 0
      if ch ~= ',' then
        index = index + 1
        drop = (index % 2 == 0 and 1 or -1) * overlap * 0.15 * size
      end
      outlined(ch, size, vec2(x + (slot - m.x) / 2, centerY + drop - m.y / 2), color, edge)
      x = x + slot
    end
    right = x
  end)
  return right
end

local shake = 0 -- 0 = still, 1 = full shake

-- How hard it should shake. Rises quickly at first, so small drifts already move a bit.
local function shakeAmount(points)
  return clamp(points / math.max(1, CONFIG.shakeMaxPoints), 0, 1) ^ 0.6
end

-- DRIFTING / TANDEM, centred. The whole word sways and rocks, harder with more points.
local function drawWord(word, centerY, width, color, s)
  local size = 46 * s
  withFont(bigFont, function()
    local m = ui.measureDWriteText(word, size)
    if m.x > width * 0.9 then
      size = size * width * 0.9 / m.x
      m = ui.measureDWriteText(word, size)
    end
    -- quick waves on top of each other: mostly sideways, only a little up and down
    local k, t = shake * CONFIG.shakeStrength, uptime * CONFIG.shakeSpeed
    local jx = (math.sin(t * 37) + math.sin(t * 23.3 + 2)) * 0.5 * 5.5 * s * k
    local jy = (math.sin(t * 31.1 + 1) + math.sin(t * 43.7 + 4)) * 0.5 * 2.2 * s * k
    ui.beginRotation()
    outlined(word, size, vec2((width - m.x) / 2 + jx, centerY - m.y / 2 + jy), color, 2 * s)
    ui.endPivotRotation(90 + math.sin(t * 27.7) * 1.8 * k, vec2(width / 2, centerY)) -- 90 means no rotation
  end)
end

-- The points, with the multiplier on top of their right end: half over the last number, half next to it.
local function drawScore(points, combo, width, color, alpha, s, multColor)
  local text = string.format('%gx', math.ceil(combo * 10) / 10)
  local size, m = 36 * s, nil
  withFont(bigFont, function() m = ui.measureDWriteText(text, size) end)
  local right = drawNumber(formatInt(points), 74 * s, width / 2, 88 * s, width * 0.96 - m.x, faded(color, alpha), 2.2 * s)
  line(bigFont, text, size, right, (88 + CONFIG.multiplierDrop) * s, 0.5, width, faded(multColor or CONFIG.labelColor, alpha), 2.2 * s)
end

---------------------------------------------------------------------
-- The counter
---------------------------------------------------------------------
-- Lettering you can click. Returns true when clicked.
local function button(id, text, size, x, centerY, align, color, hoverColor, s)
  local clicked, hovered, m = false, false, nil
  withFont(smallFont, function() m = ui.measureDWriteText(text, size) end)
  local p = vec2(x - m.x * align - 8 * s, centerY - m.y / 2 - 4 * s)
  ui.setCursor(p)
  clicked = ui.invisibleButton(id, m + vec2(16 * s, 8 * s))
  hovered = ui.itemHovered()
  line(smallFont, text, size, x, centerY, align, 9999, hovered and hoverColor or color, 1.6 * s)
  return clicked
end

local function openBoard(open)
  boardOpen = open
  if open then
    uiMoveMode = false -- clicks on the board would drag the counter along
    board.view, board.scroll = TRACK_ID, 0
    planSync(0)
  end
end

local hiddenHint = 0 -- seconds left of the reminder how to get the counter back

local function setVisible(visible)
  uiVisible, uiMoveMode = visible, false
  hiddenHint = visible and 0 or 5
end

-- LEADERBOARD / MOVE / HIDE, shown while the mouse is on the counter
local function drawButtons()
  local s = uiScale
  local pos, size = buttonBar()
  ui.transparentWindow('ddDriftButtons', pos, size, true, true, function()
    ui.drawRectFilled(vec2(0, 0), size, rgbm(0.03, 0.02, 0.05, 0.7), 8 * s)
    local function item(id, text, key, x)
      line(smallFont, key, 12 * s, x * s, 36 * s, 0.5, 120 * s, GREY, 1.1 * s)
      return button(id, text, 19 * s, x * s, 16 * s, 0.5, CONFIG.textColor, CONFIG.highlightColor, s)
    end
    if item('ddBoard', 'LEADERBOARD', 'CTRL + K', 108) then openBoard(not boardOpen) end
    if item('ddMove', uiMoveMode and 'LOCK' or 'MOVE', 'CTRL + B', 238) then uiMoveMode = not uiMoveMode end
    if item('ddHide', 'HIDE', 'CTRL + D', 325) then setVisible(false) end
  end)
end

local function wordColor()
  if trainTimer > 0 then
    local blue = math.floor(uptime / math.max(0.2, CONFIG.trainColorSeconds)) % 2 == 1
    return blue and CONFIG.tandemColor or CONFIG.textColor
  end
  return tandemTimer > 0 and CONFIG.tandemColor or CONFIG.textColor
end

local function drawCounter()
  local s = uiScale
  local w = PANEL_W * s
  ui.transparentWindow('ddDriftCounter', uiPos, vec2(w, (PANEL_H + MSG_H) * s), true, false, function()
    if uiMoveMode then
      ui.drawRectFilled(vec2(0, 0), vec2(w, PANEL_H * s), rgbm(0, 0, 0, 0.4), 8 * s)
      ui.drawRect(vec2(1, 1), vec2(w - 1, PANEL_H * s - 1), CONFIG.textColor, 8 * s)
    end

    if wasDrifting then
      drawScore(shownPoints, driftCombo, w, CONFIG.textColor, 1, s)
      drawWord(driftWord(), 30 * s, w, wordColor(), s)
    elseif result then
      local a = math.min(1, result.left)
      drawScore(result.points, result.combo, w, result.color, a, s)
      drawWord(result.word, 30 * s, w, faded(result.color, a), s)
    elseif uiMoveMode then
      drawScore(12345, 5, w, CONFIG.textColor, 1, s)
      drawWord('DRIFTING', 30 * s, w, CONFIG.textColor, s)
    elseif idleFade > 0 then -- not drifting: the same layout, darker and still
      local dark = mix(CONFIG.textColor, BLACK, CONFIG.idleDarken)
      drawScore(0, 1, w, dark, idleFade, s, mix(CONFIG.labelColor, BLACK, CONFIG.idleDarken))
      drawWord('DRIFT', 30 * s, w, faded(dark, idleFade), s)
    end

    if warning then
      line(smallFont, warning, 20 * s, w / 2, 146 * s, 0.5, w * 0.94, RED, 1.6 * s)
    else
      local text = 'PB ' .. formatInt(store[PB])
      local here = board.data[TRACK_ID]
      local rank = findMe(here and here.drift)
      if rank then text = text .. '   #' .. rank end
      line(smallFont, text, 17 * s, w / 2, 146 * s, 0.5, w * 0.94, mix(CONFIG.labelColor, WHITE, pbFlash), 1.6 * s)
    end

    local y = (PANEL_H + 14 + (uiHovered and BAR_H or 0)) * s
    if uiMoveMode then
      line(smallFont, 'DRAG OR ARROWS TO MOVE', 16 * s, w / 2, y, 0.5, w * 0.94, GREY, 1.4 * s)
      line(smallFont, 'SHIFT + ARROWS TO RESIZE', 16 * s, w / 2, y + 22 * s, 0.5, w * 0.94, GREY, 1.4 * s)
    else
      for _, m in ipairs(messages) do
        line(smallFont, m.text, 18 * s, w / 2, y, 0.5, w * 0.94, faded(m.color, math.min(1, m.left)), 1.5 * s)
        y = y + 25 * s
      end
    end
  end)
end

---------------------------------------------------------------------
-- The leaderboard window
---------------------------------------------------------------------
local BOARD_W, BOARD_H, ROW_H, ROWS = 720, 640, 38, 10

local function switchTrack(step)
  local at = 1
  for i, t in ipairs(board.tracks) do if t.id == board.view then at = i end end
  board.view = board.tracks[(at - 1 + step) % #board.tracks + 1].id
  board.scroll = 0
  planSync(0.3)
end

local function drawBoard()
  local screen = ac.getUI().windowSize
  local s = math.min(1, screen.x * 0.95 / BOARD_W, screen.y * 0.92 / BOARD_H)
  local w, h = BOARD_W * s, BOARD_H * s
  local pos = vec2((screen.x - w) / 2, (screen.y - h) / 2)
  local purple, lilac, blue = CONFIG.textColor, CONFIG.highlightColor, CONFIG.labelColor

  ui.transparentWindow('ddLeaderboard', pos, vec2(w, h), true, true, function()
    ui.drawRectFilled(vec2(0, 0), vec2(w, h), rgbm(0.03, 0.02, 0.05, 0.82), 12 * s)

    -- { and } are the thorn wings in DD Timer
    line(bigFont, bigFont and '{LEADERBOARD}' or 'LEADERBOARD', 48 * s, w / 2, 42 * s, 0.5, w * 0.94, purple, 2.2 * s)

    -- tabs
    local laps = board.tab == 'laps'
    if button('tabDrift', 'BEST DRIFTS', 24 * s, w * 0.3, 94 * s, 0.5, laps and purple or lilac, lilac, s) then
      board.tab, board.scroll = 'drift', 0
    end
    if button('tabLaps', 'TOTAL LAPS', 24 * s, w * 0.7, 94 * s, 0.5, laps and lilac or purple, lilac, s) then
      board.tab, board.scroll = 'laps', 0
    end
    local tabX = laps and w * 0.7 or w * 0.3
    ui.drawLine(vec2(tabX - 75 * s, 114 * s), vec2(tabX + 75 * s, 111 * s), lilac, 3 * s)

    -- track, with arrows to look at the other ones
    local name = board.view
    for _, t in ipairs(board.tracks) do if t.id == board.view then name = t.name end end
    line(smallFont, name:upper(), 22 * s, w / 2, 140 * s, 0.5, w * 0.72, blue, 1.6 * s)
    if #board.tracks > 1 then
      if button('prevTrack', '<', 34 * s, 40 * s, 140 * s, 0.5, purple, lilac, s) then switchTrack(-1) end
      if button('nextTrack', '>', 34 * s, w - 40 * s, 140 * s, 0.5, purple, lilac, s) then switchTrack(1) end
    end

    local data = board.data[board.view]
    local rows = data and data[board.tab] or {}
    if #rows == 0 then
      local text = 'NO LAPS YET, GO DRIVE ONE'
      if CONFIG.leaderboardUrl == '' then text = 'LEADERBOARD IS NOT SET UP YET'
      elseif not data then text = board.error and board.error:upper() or 'LOADING'
      elseif not laps then text = 'NO DRIFTS YET, GO SET ONE' end
      line(smallFont, text, 24 * s, w / 2, 340 * s, 0.5, w * 0.9, GREY, 1.6 * s)
    end

    local maxScroll = math.max(0, #rows - ROWS)
    if ui.windowHovered() then board.scroll = board.scroll - ui.mouseWheel() * 2 end
    board.scroll = clamp(math.floor(board.scroll + 0.5), 0, maxScroll)

    for i = 1, math.min(ROWS, #rows) do
      local rank = i + board.scroll
      local row = rows[rank]
      local y = (172 + (i - 0.5) * ROW_H) * s
      if row.me then
        ui.drawRectFilled(vec2(20 * s, y - ROW_H * s * 0.47), vec2(w - 20 * s, y + ROW_H * s * 0.47),
          faded(purple, 0.3), 6 * s)
      end
      local value = formatInt(row.v)
      local color = rank <= 3 and lilac or WHITE
      line(smallFont, tostring(rank), 24 * s, 52 * s, y, 0.5, 50 * s, color, 1.5 * s)
      line(smallFont, tostring(row.n), 23 * s, 88 * s, y, 0, 235 * s, color, 1.5 * s)
      line(smallFont, tostring(row.c or ''), 17 * s, 340 * s, y, 0, 215 * s, GREY, 1.3 * s)
      line(smallFont, value, 25 * s, w - 34 * s, y, 1, 145 * s, color, 1.5 * s)
    end

    if maxScroll > 0 then -- scroll position
      local top, height = 172 * s, ROWS * ROW_H * s
      local barH = height * ROWS / #rows
      local barY = top + (height - barH) * board.scroll / maxScroll
      ui.drawRectFilled(vec2(w - 12 * s, barY), vec2(w - 7 * s, barY + barH), purple, 2 * s)
    end

    if board.view == TRACK_ID then
      local rank, mine = findMe(rows), laps and store[LAPS] or store[PB]
      local foot = 'YOU: ' .. (mine > 0 and formatInt(mine) or 'NOTHING YET')
      if mine > 0 and rank then foot = foot .. '   #' .. rank end
      line(smallFont, foot, 20 * s, 34 * s, 604 * s, 0, w * 0.6, blue, 1.5 * s)
    end
    if button('closeBoard', 'CLOSE', 24 * s, w - 34 * s, 604 * s, 1, purple, lilac, s) then openBoard(false) end
  end)
end

---------------------------------------------------------------------
-- CSP callbacks
---------------------------------------------------------------------
addMessage('CTRL + K for the leaderboard', CONFIG.labelColor)

local function updateKeys(car)
  if ac.getUI().wantCaptureKeyboard then return end -- typing in chat
  local K = ac.KeyIndex
  local ctrl = ac.isKeyDown(K.Control)

  if justPressed('board', ctrl and ac.isKeyDown(K.K)) then openBoard(not boardOpen) end

  if justPressed('hide', ctrl and ac.isKeyDown(K.D)) then
    setVisible(not uiVisible)
  end

  if justPressed('move', ctrl and ac.isKeyDown(K.B)) and uiVisible then uiMoveMode = not uiMoveMode end

  if justPressed('sound', not ctrl and ac.isKeyDown(K.M)) then
    soundEnabled = not soundEnabled
    if not soundEnabled and pbPlayer then pcall(function() pbPlayer:pause() end) end
    addMessage(soundEnabled and 'PB sound on' or 'PB sound off')
  end

  if justPressed('reorient', ac.isKeyDown(K.Delete)) and car.speedKmh < CONFIG.reorientMaxSpeed then
    local fwd = ac.getCameraForward()
    physics.setCarPosition(0, car.position, vec3(fwd.x, 0, fwd.z):normalize()) -- keeps the car level
  end
end

function script.update(dt)
  uptime = uptime + dt
  local car = ac.getCar(0)
  updateKeys(car)
  updateDrift(car, dt)
  updateLaps(car, dt)
  updateSync(dt)

  shownPoints = math.applyLag(shownPoints, driftPoints, 0.85, dt)
  shake = math.applyLag(shake, shakeAmount(driftPoints), 0.92, dt) -- eases in and out
  pbFlash = math.max(0, pbFlash - dt * 0.4)
  idleFade = (wasDrifting or result) and 0 or math.min(1, idleFade + dt * 3)
  if result then
    result.left = result.left - dt
    if result.left <= 0 then result = nil end
  end
  for i = #messages, 1, -1 do
    messages[i].left = messages[i].left - dt
    if messages[i].left <= 0 then table.remove(messages, i) end
  end
end

function script.drawUI()
  updateMove(ac.getUI().dt)
  if uiVisible then
    drawCounter()
    if uiHovered then drawButtons() end
  elseif hiddenHint > 0 then
    hiddenHint = hiddenHint - ac.getUI().dt
    local s = uiScale
    ui.transparentWindow('ddDriftHidden', uiPos, vec2(PANEL_W * s, 40 * s), true, false, function()
      line(smallFont, 'CTRL + D TO SHOW THE COUNTER AGAIN', 17 * s, PANEL_W * s / 2, 20 * s, 0.5, PANEL_W * s * 0.94,
        faded(GREY, math.min(1, math.max(0, hiddenHint))), 1.5 * s)
    end)
  end
  if boardOpen then drawBoard() end
end
