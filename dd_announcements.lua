-- Server announcements and admin warnings in the Drift Delinquents style (CSP online script).
-- Everyone:   /say Server restarts in 10 minutes
-- One player: /say @12 Stop ramming        (12 = the player's session ID, the admin app fills it in)
-- Only admins can use /say, the server checks that itself.

-- ===== Settings =====
local DURATION = 7       -- seconds each message stays up
local POSITION_Y = 0.30  -- 0 = top of the screen, 0.5 = middle
local TEXT_SIZE = 64
local WARNING_TITLE = "ADMIN WARNING"
local ONLY_SAY = true      -- true = only admin /say messages and warnings, false = all server messages
local MAX_LENGTH = 160   -- longer server messages (like /help lists) stay in chat only

-- server messages containing any of these stay in chat only
local IGNORE = {
  "Vote for next", "vote ended", "Your vote for", "You voted already", "Invalid choice",
}
-- ====================

local ASSETS_ZIP = "https://raw.githubusercontent.com/assettotooking/DriftDelinquents/main/dd_vote_assets.zip"

local config = ac.configValues({
  TEXT_COLOR = rgbm(0.65, 0.01, 0.96, 1),  -- logo purple
  TITLE_COLOR = rgbm(0.86, 0.66, 1, 1),    -- "ADMIN WARNING"
})

local font, loaded = "Impact", false -- until the zip has downloaded
web.loadRemoteAssets(ASSETS_ZIP, function(err, folder)
  if err or not folder then
    ac.warn("[DD Announce] font download failed: " .. tostring(err))
    return
  end
  font, loaded = "DD Thorn:" .. folder, true
end)

local queue = {} -- the first one is on screen
local MAX_QUEUE = 5

local function add(text, title)
  local item = { text = text:upper(), title = title, left = DURATION }
  if title then
    -- warnings go ahead of announcements, but after earlier warnings
    local at = 1
    while queue[at] and queue[at].title do at = at + 1 end
    table.insert(queue, at, item)
    if queue[at + 1] then queue[at + 1].left = DURATION end -- show the interrupted one again in full
  else
    table.insert(queue, item)
  end
  while #queue > MAX_QUEUE do table.remove(queue) end
end

ac.onChatMessage(function(message, senderCarIndex)
  if senderCarIndex ~= -1 then return false end -- server messages only

  local said = message:match("^CONSOLE: (.+)$")
  if said then
    local id, warning = said:match("^@(%d+)%s+(.+)$")
    if id then
      if tonumber(id) ~= ac.getCar(0).sessionID then return true end -- for someone else: hide it
      add(warning, WARNING_TITLE)
    else
      add(said)
    end
    return false
  end

  if ONLY_SAY or #message > MAX_LENGTH or not message:find("%S") then return false end
  if message:find("^%s*/") or message:find("^%$CSP") then return false end -- vote options, CSP commands
  for _, part in ipairs(IGNORE) do
    if message:find(part, 1, true) then return false end
  end
  add(message)
  return false -- keep the message visible in chat
end)

function script.update(dt)
  local item = queue[1]
  if item then
    item.left = item.left - dt
    if item.left <= 0 then table.remove(queue, 1) end
  end
end

local AROUND = { {-3,0}, {3,0}, {0,-3}, {0,3}, {-2,-2}, {2,-2}, {-2,2}, {2,2} }

local function faded(c, alpha)
  return rgbm(c.r, c.g, c.b, c.mult * alpha)
end

-- { and } are the thorn "wings" in DD Thorn
local function winged(text)
  return loaded and "{" .. text .. "}" or text
end

local function wrap(text, size, width)
  local lines, line = {}, ""
  for word in text:gmatch("%S+") do
    local try = line == "" and word or line .. " " .. word
    if line ~= "" and ui.measureDWriteText(winged(try), size).x > width then
      table.insert(lines, line)
      line = word
    else
      line = try
    end
  end
  if line ~= "" then table.insert(lines, line) end
  return lines
end

-- draws one centred line and returns the y of the next one
local function drawLine(text, size, y, width, color, alpha)
  text = winged(text)
  local m = ui.measureDWriteText(text, size)
  if m.x > width then
    size = size * width / m.x
    m = ui.measureDWriteText(text, size)
  end
  local pos = vec2((width - m.x) / 2, y)
  local black = rgbm(0, 0, 0, alpha)
  for _, o in ipairs(AROUND) do
    ui.dwriteDrawText(text, size, pos + vec2(o[1], o[2]), black)
  end
  ui.dwriteDrawText(text, size, pos, faded(color, alpha))
  return y + m.y
end

function script.drawUI()
  local item = queue[1]
  if not item then return end

  local screen = ac.getUI().windowSize
  local width = math.min(1500, screen.x * 0.85)
  local alpha = math.max(0, math.min(1, item.left * 2, (DURATION - item.left) * 4))

  -- see-through window that lets clicks pass
  ui.transparentWindow("ddAnnouncement", vec2((screen.x - width) / 2, screen.y * POSITION_Y),
    vec2(width, screen.y * (1 - POSITION_Y)), true, false, function()
      ui.pushDWriteFont(font)
      local y = 10
      if item.title then y = drawLine(item.title, TEXT_SIZE * 0.7, y, width, config.TITLE_COLOR, alpha) end
      for _, line in ipairs(wrap(item.text, TEXT_SIZE, width)) do
        y = drawLine(line, TEXT_SIZE, y, width, config.TEXT_COLOR, alpha)
      end
      ui.popDWriteFont()
    end)
end
