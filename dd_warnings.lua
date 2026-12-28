-- Drift Delinquents: shows private admin warnings in big text on the warned driver's screen only.
-- Loaded by every player through csp_extra_options.ini.

-- Optional: direct link to dd_font.zip for the metal lettering. Empty uses a Windows font.
local FONT_ZIP = ''
local FONT_NAME = 'Metal Mania'
local SECONDS = 8

local KEY_A, KEY_B = 1454793185, 217761862   -- fingerprint of the admins' warnkey.txt

local font = 'Impact:@System'
if FONT_ZIP ~= '' then
  web.loadRemoteAssets(FONT_ZIP, function (err, folder)
    if not err or err == '' then font = FONT_NAME .. ':' .. folder end
  end)
end

local function mark(text, m)
  local v = 7
  for i = 1, #text do v = (v * m + text:byte(i)) % 2147483647 end
  return v
end

local shown, left = nil, 0
local reply
reply = ac.OnlineEvent({
  ac.StructItem.key('dd_private_warning_v1'),
  ddTo = ac.StructItem.int32(),
  ddAck = ac.StructItem.int32(),
  ddKey = ac.StructItem.string(32),
  ddText = ac.StructItem.string(120),
}, function (sender, data)
  if data.ddAck ~= 0 or not sender or data.ddTo ~= ac.getCar(0).sessionID then return end
  local key = tostring(data.ddKey)
  if mark(key, 131) ~= KEY_A or mark(key, 257) ~= KEY_B then return end
  shown, left = tostring(data.ddText), SECONDS
  local back = sender.sessionID
  setTimeout(function () reply({ ddTo = back, ddAck = 1 }, false, back) end, 0.3)
end, ac.SharedNamespace.Shared)

function script.update(dt)
  if left > 0 then left = left - dt end
end

function script.drawUI()
  if left <= 0 then return end
  local screen = ac.getUI().windowSize
  local alpha = math.min(1, left)  -- fades out during the last second
  ui.transparentWindow('ddWarning', vec2(0, screen.y * 0.18), vec2(screen.x, 360), true, function ()
    ui.pushDWriteFont(font)
    local function line(text, size, y, color)
      for _, o in ipairs({ { 3, 3, true }, { 0, 0 } }) do  -- shadow first
        ui.setCursor(vec2(screen.x * 0.15 + o[1], y + o[2]))
        ui.dwriteTextAligned(text, size, ui.Alignment.Center, ui.Alignment.Start,
          vec2(screen.x * 0.7, size * 3.2), true, o[3] and rgbm(0, 0, 0, alpha) or color)
      end
    end
    line('ADMIN WARNING', 64, 0, rgbm(0.66, 0.24, 1, alpha))
    line(shown, 44, 90, rgbm(1, 1, 1, alpha))
    ui.popDWriteFont()
  end)
end
