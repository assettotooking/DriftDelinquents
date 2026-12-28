-- Drift Delinquents private admin warnings (CSP online script).
-- Only the warned driver sees them, in the same style as dd_announcements.lua.
-- Loaded by every player through csp_extra_options.ini.

-- ===== Settings =====
local DURATION = 7       -- seconds the warning stays up
local POSITION_Y = 0.30  -- 0 = top of the screen, 0.5 = middle
local TEXT_SIZE = 64
local WARNING_TITLE = "ADMIN WARNING"
-- ====================

-- SHA-256 of the admins' warnkey.txt. The key itself is never in this file.
local FINGERPRINT = "26d944acf7b189875f11b8c20f8587b4867d8cba05857051c4254655008b7ae8"

local ASSETS_ZIP = "https://raw.githubusercontent.com/assettotooking/DriftDelinquents/main/dd_vote_assets.zip"

local config = ac.configValues({
  TEXT_COLOR = rgbm(0.65, 0.01, 0.96, 1),  -- logo purple
  TITLE_COLOR = rgbm(0.86, 0.66, 1, 1),    -- "ADMIN WARNING"
})

local font, loaded = "Impact", false -- until the zip has downloaded
web.loadRemoteAssets(ASSETS_ZIP, function(err, folder)
  if err or not folder then
    ac.warn("[DD Warnings] font download failed: " .. tostring(err))
    return
  end
  font, loaded = "DD Thorn:" .. folder, true
end)

-- SHA-256, used to check the admin key
local band, bxor, bnot, ror, shr, tobit = bit.band, bit.bxor, bit.bnot, bit.ror, bit.rshift, bit.tobit
local K = {
  tobit(0x428a2f98), tobit(0x71374491), tobit(0xb5c0fbcf), tobit(0xe9b5dba5),
  tobit(0x3956c25b), tobit(0x59f111f1), tobit(0x923f82a4), tobit(0xab1c5ed5),
  tobit(0xd807aa98), tobit(0x12835b01), tobit(0x243185be), tobit(0x550c7dc3),
  tobit(0x72be5d74), tobit(0x80deb1fe), tobit(0x9bdc06a7), tobit(0xc19bf174),
  tobit(0xe49b69c1), tobit(0xefbe4786), tobit(0x0fc19dc6), tobit(0x240ca1cc),
  tobit(0x2de92c6f), tobit(0x4a7484aa), tobit(0x5cb0a9dc), tobit(0x76f988da),
  tobit(0x983e5152), tobit(0xa831c66d), tobit(0xb00327c8), tobit(0xbf597fc7),
  tobit(0xc6e00bf3), tobit(0xd5a79147), tobit(0x06ca6351), tobit(0x14292967),
  tobit(0x27b70a85), tobit(0x2e1b2138), tobit(0x4d2c6dfc), tobit(0x53380d13),
  tobit(0x650a7354), tobit(0x766a0abb), tobit(0x81c2c92e), tobit(0x92722c85),
  tobit(0xa2bfe8a1), tobit(0xa81a664b), tobit(0xc24b8b70), tobit(0xc76c51a3),
  tobit(0xd192e819), tobit(0xd6990624), tobit(0xf40e3585), tobit(0x106aa070),
  tobit(0x19a4c116), tobit(0x1e376c08), tobit(0x2748774c), tobit(0x34b0bcb5),
  tobit(0x391c0cb3), tobit(0x4ed8aa4a), tobit(0x5b9cca4f), tobit(0x682e6ff3),
  tobit(0x748f82ee), tobit(0x78a5636f), tobit(0x84c87814), tobit(0x8cc70208),
  tobit(0x90befffa), tobit(0xa4506ceb), tobit(0xbef9a3f7), tobit(0xc67178f2),
}
local function sha256(msg)
  local h = { tobit(0x6a09e667), tobit(0xbb67ae85), tobit(0x3c6ef372), tobit(0xa54ff53a), tobit(0x510e527f), tobit(0x9b05688c), tobit(0x1f83d9ab), tobit(0x5be0cd19) }
  local data = msg .. "\128" .. string.rep("\0", (55 - #msg) % 64) .. "\0\0\0\0"
  local bits = #msg * 8
  data = data .. string.char(band(shr(bits, 24), 255), band(shr(bits, 16), 255), band(shr(bits, 8), 255), band(bits, 255))
  for start = 1, #data, 64 do
    local w = {}
    for i = 0, 15 do
      local p, q, r, s = data:byte(start + i * 4, start + i * 4 + 3)
      w[i] = tobit(p * 16777216 + q * 65536 + r * 256 + s)
    end
    for i = 16, 63 do
      local x, y = w[i - 15], w[i - 2]
      w[i] = tobit(w[i - 16] + bxor(ror(x, 7), ror(x, 18), shr(x, 3)) + w[i - 7] + bxor(ror(y, 17), ror(y, 19), shr(y, 10)))
    end
    local a, b, c, d, e, f, g, l = h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]
    for i = 0, 63 do
      local t1 = tobit(l + bxor(ror(e, 6), ror(e, 11), ror(e, 25)) + bxor(band(e, f), band(bnot(e), g)) + K[i + 1] + w[i])
      local t2 = tobit(bxor(ror(a, 2), ror(a, 13), ror(a, 22)) + bxor(band(a, b), band(a, c), band(b, c)))
      a, b, c, d, e, f, g, l = tobit(t1 + t2), a, b, c, tobit(d + t1), e, f, g
    end
    for i, v in ipairs({ a, b, c, d, e, f, g, l }) do h[i] = tobit(h[i] + v) end
  end
  local out = {}
  for i = 1, 8 do out[i] = bit.tohex(h[i]) end
  return table.concat(out)
end

local queue = {} -- the first one is on screen
local MAX_QUEUE = 5

local reply
reply = ac.OnlineEvent({
  ac.StructItem.key('dd_private_warning_v1'),
  ddTo = ac.StructItem.int32(),
  ddAck = ac.StructItem.int32(),
  ddKey = ac.StructItem.string(32),
  ddText = ac.StructItem.string(120),
}, function(sender, data)
  if data.ddAck ~= 0 or not sender or data.ddTo ~= ac.getCar(0).sessionID then return end
  if sha256(tostring(data.ddKey)) ~= FINGERPRINT then return end
  if #queue < MAX_QUEUE then
    table.insert(queue, { text = tostring(data.ddText):upper(), title = WARNING_TITLE, left = DURATION })
  end
  local back = sender.sessionID
  setTimeout(function() reply({ ddTo = back, ddAck = 1 }, false, back) end, 0.3)
end, ac.SharedNamespace.Shared)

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
  ui.transparentWindow("ddWarning", vec2((screen.x - width) / 2, screen.y * POSITION_Y),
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
