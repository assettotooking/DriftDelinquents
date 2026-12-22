-- Weather vote GUI for AssettoServer's VotingWeatherPlugin (CSP online script).
-- Reads the vote from server chat and sends /w <number> just before the vote ends.
-- You can change your pick until then.

local VOTE_DURATION = 30 -- same as VotingDurationSeconds in plugin_voting_weather_cfg.yml

-- values can be overridden in csp_extra_options.ini (red, green, blue, opacity: 0 to 1)
local config = ac.configValues({ BUTTON_COLOR = rgbm(0.15, 0.35, 0.8, 1) })

local function shade(c, k)
  return rgbm(math.min(c.r * k, 1), math.min(c.g * k, 1), math.min(c.b * k, 1), c.mult)
end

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

  if message:find("Vote for next weather", 1, true) then
    reset()
    timeLeft = VOTE_DURATION
  elseif message:find("Weather vote ended", 1, true) then
    reset()
  else
    local id, name = message:match("^%s*/w (%d+) %- (.+)$")
    if id and timeLeft > 0 then
      table.insert(options, { id = tonumber(id), name = name })
    end
  end
  return false -- keep the message visible in chat
end)

function script.update(dt)
  if timeLeft > 0 then
    timeLeft = timeLeft - dt
    if voted ~= nil and not sent and timeLeft <= SEND_AT then
      sent = true
      ac.sendChatMessage("/w " .. voted)
    end
    if timeLeft <= 0 then reset() end
  end
end

local function drawVote()
  if #options == 0 then return end
  local screen = ac.getUI().windowSize
  local clock = string.format("(%d:%02d)", math.floor(timeLeft / 60), math.floor(timeLeft % 60))

  if not open then
    -- small button on the middle left
    ui.transparentWindow("weatherVoteButton", vec2(20, screen.y / 2 - 40), vec2(130, 80), false, true, function()
      if ui.button("Weather vote\n" .. clock .. "###openVote", vec2(-0.1, 60)) then open = true end
    end)
    return
  end

  local size = vec2(360, 120 + #options * 44)
  local pos = vec2((screen.x - size.x) / 2, (screen.y - size.y) / 2)

  ui.transparentWindow("weatherVoteGui", pos, size, false, true, function()
    ui.text("Vote for next weather  " .. clock)

    for _, o in ipairs(options) do
      local label = (voted == o.id and "> " or "") .. o.name .. "##vote" .. o.id
      if ui.button(label, vec2(-0.1, 36)) and not sent then voted = o.id end
    end

    if ui.button("Close", vec2(-0.1, 28)) then open = false end
    if sent then ui.text("Vote sent")
    elseif voted ~= nil then ui.text("Sends at 0:01, you can still change") end
  end)
end

function script.drawUI()
  local c = config.BUTTON_COLOR
  ui.pushStyleColor(ui.StyleColor.Button, c)
  ui.pushStyleColor(ui.StyleColor.ButtonHovered, shade(c, 1.25))
  ui.pushStyleColor(ui.StyleColor.ButtonActive, shade(c, 0.75))
  ui.pushStyleVar(ui.StyleVar.FrameRounding, 12)
  drawVote()
  ui.popStyleVar()
  ui.popStyleColor(3)
end
