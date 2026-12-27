-- Track vote GUI for AssettoServer's VotingPresetPlugin (CSP online script).
-- Reads the vote from server chat and sends /vt <number> just before the vote ends.
-- You can change your pick until then.

local VOTE_DURATION = 100 -- same as VotingDurationSeconds in plugin_voting_preset_cfg.yml

-- zip with the thorn font, a plain font for small text and the logo
local ASSETS_ZIP = "https://raw.githubusercontent.com/assettotooking/DriftDelinquents/main/dd_vote_assets.zip"

-- values can be overridden in csp_extra_options.ini (red, green, blue, opacity: 0 to 1)
local config = ac.configValues({
  TEXT_COLOR = rgbm(0.65, 0.01, 0.96, 1),  -- logo purple
  HOVER_COLOR = rgbm(0.86, 0.66, 1, 1),    -- hovered and picked
})

local font, smallFont, logo = "Impact", "Impact", nil -- until the zip has downloaded
web.loadRemoteAssets(ASSETS_ZIP, function(err, folder)
  if err or not folder then
    ac.warn("[TrackVote] asset download failed: " .. tostring(err))
    return
  end
  font = "DD Thorn:" .. folder
  smallFont = "New Rocker:" .. folder
  logo = folder .. "/dd_logo.png"
end)

local options = {}
local timeLeft = 0
local voted = nil
local open = false
local sent = false
local SEND_AT = 1 -- seconds left when your pick is sent

local function reset()
  options, timeLeft, voted, open, sent = {}, 0, nil, false, false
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
      table.insert(options, { id = tonumber(id), name = name })
    end
  end
  return false -- keep the message visible in chat
end)

local animTime, frameTime = 0, 0 -- drive the hover wobble
local wobble = {} -- per item: 0 is still, 1 is full shake

function script.update(dt)
  animTime, frameTime = animTime + dt, dt
  if timeLeft > 0 then
    timeLeft = timeLeft - dt
    if voted ~= nil and not sent and timeLeft <= SEND_AT then
      sent = true
      ac.sendChatMessage("/vt " .. voted)
    end
    if timeLeft <= 0 then reset() end
  end
end

local BLACK = rgbm(0, 0, 0, 1)
local AROUND = { {-3,0}, {3,0}, {0,-3}, {0,3}, {-2,-2}, {2,-2}, {-2,2}, {2,2} }

local function outlined(text, size, pos, color)
  for _, o in ipairs(AROUND) do
    ui.dwriteDrawText(text, size, pos + vec2(o[1], o[2]), BLACK)
  end
  ui.dwriteDrawText(text, size, pos, color)
end

-- the logo, centred, with a black edge
local function drawLogo(width)
  local size = vec2(width, width * 212 / 465)
  local pos = ui.getCursor() + vec2((ui.availableSpaceX() - width) / 2, 0)
  if logo then
    for _, o in ipairs(AROUND) do
      local p = pos + vec2(o[1], o[2])
      ui.drawImage(logo, p, p + size, BLACK)
    end
    ui.drawImage(logo, pos, pos + size, rgbm.colors.white)
  end
  ui.dummy(vec2(ui.availableSpaceX(), size.y))
end

local SLASH_AT = 0.66 -- just below the baseline, as a share of line height

-- purple stroke with a black edge under your pick
local function slash(pos, m)
  local y = pos.y + m.y * SLASH_AT
  local a, b = vec2(pos.x, y + 4), vec2(pos.x + m.x, y - 3)
  ui.drawLine(a, b, BLACK, 9)
  ui.drawLine(a, b, config.TEXT_COLOR, 4)
end

-- centred, tilted lettering. With an id it is clickable and replaces a button.
local function slab(id, text, size, tilt, picked, small, colWidth)
  local width, height = colWidth or ui.availableSpaceX(), size * 1.5
  local start = ui.getCursor()
  local clicked, hovered = false, false
  if id then
    clicked = ui.invisibleButton(id, vec2(width, height))
    hovered = ui.itemHovered()
  else
    ui.dummy(vec2(width, height))
  end

  ui.pushDWriteFont(small and smallFont or font)
  -- { and } are the thorn "wings" in DD Thorn
  if not small and logo then text = "{" .. text .. "}" end
  local m = ui.measureDWriteText(text, size)
  if m.x > width - 30 then -- shrink long track names to fit
    size = size * (width - 30) / m.x
    m = ui.measureDWriteText(text, size)
  end

  local pos = start + vec2((width - m.x) / 2, (height - m.y) / 2)
  local color = (picked or hovered) and config.HOVER_COLOR or config.TEXT_COLOR

  local k = 0
  if id then -- ease the shake in and out over about a fifth of a second
    k = math.max(0, math.min(1, (wobble[id] or 0) + (hovered and frameTime or -frameTime) * 5))
    wobble[id] = k
  end
  pos = pos + vec2(math.sin(animTime * 26) * 1.5 * k, math.sin(animTime * 21 + 1) * k)

  ui.beginRotation()
  outlined(text, size, pos, color)
  if picked then slash(pos, m) end
  ui.endRotation(90 + tilt + math.sin(animTime * 23) * 1.2 * k) -- 90 means no rotation
  ui.popDWriteFont()
  return clicked
end

local function window(id, pos, size, content)
  ui.transparentWindow(id, pos, size, false, true, content)
end

local function drawVote()
  if #options == 0 then return end
  local screen = ac.getUI().windowSize
  local clock = string.format("%d:%02d", math.floor(timeLeft / 60), math.floor(timeLeft % 60))

  if not open then
    -- logo and lettering at the top centre
    window("trackVoteButton", vec2(screen.x / 2 - 210, 40), vec2(420, 200), function()
      drawLogo(240)
      if slab("openVote", "TRACK VOTE " .. clock, 34, 0) then open = true end
    end)
    return
  end

  local cols = #options > 5 and 2 or 1 -- long lists split so they fit on screen
  local rows = math.ceil(#options / cols)
  local size = vec2(cols * 520 + 20, 370 + rows * 64)
  local pos = vec2((screen.x - size.x) / 2, (screen.y - size.y) / 2)

  window("trackVoteGui", pos, size, function()
    drawLogo(360)
    slab(nil, "NEXT TRACK " .. clock, 40, 0)

    local start = ui.getCursor()
    local colWidth = ui.availableSpaceX() / cols
    for i, o in ipairs(options) do
      local id = not sent and ("vote" .. o.id) or nil
      local tilt = i % 2 == 0 and 1.5 or -1.5
      local col, row = math.floor((i - 1) / rows), (i - 1) % rows
      ui.setCursor(start + vec2(col * colWidth, row * 64))
      if slab(id, o.name:upper(), 40, tilt, voted == o.id, false, colWidth) then voted = o.id end
    end
    ui.setCursor(start + vec2(0, rows * 64))

    if slab("closeVote", "Close", 28, 0, false, true) then open = false end
    if sent then slab(nil, "Vote sent", 24, 0, false, true)
    elseif voted ~= nil then slab(nil, "Sends at 0:01, you can still change", 22, 0, false, true) end
  end)
end

function script.drawUI()
  drawVote()
end
