-- Network prototype: measurements to decide how scans could be shared between players over addon messages.
-- Temporary: the sharing module will replace it.
--   /bahdb nettest size  the last scan of each house as a network payload in a few formats: encoded size, number of
--       messages and minutes to send them at 1 message per second (the limit measured on a channel)
--   /bahdb nettest send [channel|whisper|guild] [seconds]  tries one 255 byte addon message every 0.1s and counts the
--       echoes (the sender gets its own messages back): which send results still arrive, sustained rate, lag, and
--       whether every byte value 1-255 arrives unchanged. The whisper test whispers yourself, under the name a channel
--       test saw on your own messages (WoW Forever names have two parts: "Name Surname").
local _, ns = ...

local LibDeflate = LibStub("LibDeflate")

local PREFIX = "BAHDBtest"
local CHANNEL = "BetterAHDBtest"
local MSG_LEN = 255 -- addon message limit
local MSG_PER_MIN = 60 -- measured: a burst of 10, then 1 per second
local CHUNK_LINES = 1000 -- keys per compressed piece
local GRACE = 10 -- seconds to wait for echoes after the last send
local TICK = 0.1 -- one send attempt per tick, so at most 10 messages per second

C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)

local function kb(n) return ("%.1f KB"):format(n / 1024) end

-- Payload size ------------------------------------------------------------------------------------------------------

-- {key, itemID, suffix, min, median, qty} of every key the house's last scan saw (suffix: "" or ":bonusIDs"), and
-- that scan {ts, auctions, items}; nil if the house has no scan.
local function scanEntries(self, houseKey)
  local h = self.sv.houses[houseKey]
  local last = self:LastScan(houseKey)
  if not (h and last) then return end
  local ts = ("%.0f"):format(last[1])
  local entries = {}
  for key, s in pairs(h.recent) do
    local pts, minU, median, qty = (s:match("(%S+)$") or ""):match("^(%d+),(%d+),(%d+),(%d+)$")
    if pts == ts then
      local id, suffix = tostring(key):match("^(%d+)(.*)$")
      entries[#entries + 1] = {tostring(key), tonumber(id), suffix, tonumber(minU), tonumber(median), tonumber(qty)}
    end
  end
  return entries, last
end

-- 3 significant digits: 1234567 -> "123e4" (prices within 0.5%, and far fewer distinct strings for deflate).
local function round3(p)
  if p < 1000 then return ("%d"):format(p) end
  local e = 0
  while p >= 1000 do p, e = p / 10, e + 1 end
  return ("%de%d"):format(math.floor(p + 0.5), e)
end

-- As saved now: "key,min,median,qty".
local function plainLine(e) return ("%s,%.0f,%.0f,%d"):format(e[1], e[4], e[5], e[6]) end

-- Sorted by itemID, each one as the difference from the previous one, prices to 3 digits, median left out when it
-- is the min: "3:12721,123e2,,4".
local function compactLines(entries, withSuffixes)
  local list = {}
  for _, e in ipairs(entries) do
    if withSuffixes or e[3] == "" then list[#list + 1] = e end
  end
  table.sort(list, function(a, b)
    if a[2] ~= b[2] then return a[2] < b[2] end
    return a[3] < b[3]
  end)
  local lines, prev = {}, 0
  for i, e in ipairs(list) do
    local minS, medS = round3(e[4]), round3(e[5])
    lines[i] = ("%d%s,%s,%s,%d"):format(e[2] - prev, e[3], minS, medS == minS and "" or medS, e[6])
    prev = e[2]
  end
  return lines
end

-- Compressed in pieces of CHUNK_LINES lines (as the sender would, so the game doesn't freeze) and encoded for addon
-- messages: total bytes, slowest piece in ms, whether every piece decodes back.
local function pack(lines)
  local total, slowest, ok = 0, 0, true
  for i = 1, #lines, CHUNK_LINES do
    local piece = table.concat(lines, "\n", i, math.min(i + CHUNK_LINES - 1, #lines))
    local t = debugprofilestop()
    local enc = LibDeflate:EncodeForWoWAddonChannel(LibDeflate:CompressDeflate(piece, {level = 9}))
    slowest = math.max(slowest, debugprofilestop() - t)
    total = total + #enc
    ok = ok and LibDeflate:DecompressDeflate(LibDeflate:DecodeForWoWAddonChannel(enc)) == piece
  end
  return total, slowest, ok
end

local function measureHouse(self, houseKey)
  local entries, last = scanEntries(self, houseKey)
  if not entries then return end
  local items = 0
  for _, e in ipairs(entries) do
    if e[3] == "" then items = items + 1 end
  end
  self:Print("%s: scan %s ago, %s keys (%s items, %s suffix variants)", houseKey, self:Age(last[1]),
             self:Num(#entries), self:Num(items), self:Num(#entries - items))
  local plain = {}
  for i, e in ipairs(entries) do plain[i] = plainLine(e) end
  for _, f in ipairs({{"as saved", plain}, {"compact", compactLines(entries, true)},
                      {"compact, no suffixes", compactLines(entries, false)}}) do
    local raw = 0
    for _, l in ipairs(f[2]) do raw = raw + #l + 1 end
    local bytes, slowest, ok = pack(f[2])
    local msgs = math.ceil(bytes / (MSG_LEN - 1))
    print(("  %s: raw %s, sent %s = %s messages = %.0f min (slowest piece %.0f ms%s)"):format(f[1], kb(raw), kb(bytes),
          self:Num(msgs), msgs / MSG_PER_MIN, slowest, ok and "" or ", |cFFFF4040round trip FAILED|r"))
  end
end

local function measureSizes(self)
  local keys = {}
  for houseKey in pairs(self.sv.houses) do
    if self:LastScan(houseKey) then keys[#keys + 1] = houseKey end
  end
  if #keys == 0 then return self:Print("no scans yet") end
  table.sort(keys)
  self:Print("measuring %d houses...", #keys)
  local i = 0
  local function nextHouse()
    i = i + 1
    if not keys[i] then return end
    measureHouse(self, keys[i])
    C_Timer.After(0.1, nextHouse)
  end
  C_Timer.After(0.1, nextHouse)
end

-- Send test ---------------------------------------------------------------------------------------------------------

local bytes = {}
for b = 1, 255 do bytes[b] = string.char(b) end
local ALL_BYTES = table.concat(bytes) -- the byte check message; data messages start with "D"

local resultNames = {}
for k, v in pairs(Enum.SendAddonMessageResult or {}) do resultNames[v] = k end
local R = Enum.SendAddonMessageResult or {}
-- results that may still deliver the message (the channel test got the ChannelThrottle ones back)
local MAYBE_SENT = {[R.Success or 0] = true, [R.ChannelThrottle or -1] = true}
-- results that only mean "not now"
local RETRY = {[R.AddonMessageThrottle or -1] = true}

local selfSender -- your name as others see it on your addon messages, learned from your channel echoes
local test -- the running send test

-- Result name, whether it may have been sent, whether to stop the test.
local function send(msg)
  local ok, r = pcall(C_ChatInfo.SendAddonMessage, PREFIX, msg, test.chatType, test.target)
  if not ok then return "error: " .. tostring(r), false, true end
  if type(r) == "number" then
    return resultNames[r] or ("result " .. r), MAYBE_SENT[r], not (MAYBE_SENT[r] or RETRY[r])
  end
  if r == false then return "false", false, false end
  return tostring(r), true, false -- true or no result: older client, sent
end

local function tally(t, name) t[name] = (t[name] or 0) + 1 end

local function joinTally(t)
  local list = {}
  for name, n in pairs(t) do list[#list + 1] = name .. " " .. n end
  table.sort(list)
  return #list > 0 and table.concat(list, ", ") or "none"
end

local function byteCheckText(text)
  if text == ALL_BYTES then return "|cFF40FF40ok|r" end
  local at = 1
  while at <= #text and text:byte(at) == at do at = at + 1 end
  return ("|cFFFF4040changed|r: %d bytes arrived, first difference at byte %d"):format(#text, at)
end

local function report(self)
  local t = test
  local late = 0
  for _, at in ipairs(t.sentAt) do
    if at >= 5 then late = late + 1 end
  end
  local rate = t.elapsed > 5 and late / (t.elapsed - 5) or 0
  local echoed = 0
  for _, n in pairs(t.echoes) do echoed = echoed + n end
  local lag = echoed > 0 and t.lagSum / echoed or 0

  self:Print("nettest %s, %.0fs%s:", t.chatType, t.elapsed, t.aborted and (" |cFFFF4040stopped:|r " .. t.aborted) or "")
  print(("  %d attempts, results: %s"):format(t.attempts, joinTally(t.results)))
  print(("  echoes by send result: %s; lag avg %.2fs max %.2fs"):format(joinTally(t.echoes), lag, t.lagMax))
  print(("  maybe sent after the first 5s: %.2f/s = %.0f bytes/s"):format(rate, rate * MSG_LEN))
  local byteCheck = "no echo"
  for _, echo in ipairs(t.byteEchoes) do
    if echo[2] == selfSender then byteCheck = byteCheckText(echo[1]) end
  end
  print("  bytes 1-255 in one message: " .. (t.byteSent and byteCheck or ("not sent (" .. t.byteResult .. ")")))
  print(("  your name: UnitName %q, on your messages %q"):format(UnitName("player") or "?", selfSender or "?"))
  if next(t.others) then print("  messages from other players: " .. joinTally(t.others)) end
  if t.joined then LeaveChannelByName(CHANNEL) end
  test = nil
end

local function stop(self, why)
  local t = test
  if not t or t.stopped then return end
  t.stopped, t.aborted = true, why
  t.elapsed = GetTime() - t.start
  t.ticker:Cancel()
  C_Timer.After(GRACE, function() report(self) end)
end

local function run(self)
  local t = test
  t.start = GetTime()
  local name, maybe = send(ALL_BYTES)
  t.byteResult, t.byteSent = name, maybe
  local seq = 0
  t.ticker = C_Timer.NewTicker(TICK, function()
    if GetTime() - t.start >= t.seconds then return stop(self) end
    seq = seq + 1
    local result, maybeSent, fatal = send(("D%s,%d,%.3f,"):format(t.nonce, seq, GetTime()))
    t.attempts = t.attempts + 1
    tally(t.results, result)
    if maybeSent then
      t.sentAt[#t.sentAt + 1] = GetTime() - t.start
      t.resultOf[seq] = result
    end
    if fatal then stop(self, result) end
  end)
  self:Print("nettest %s: sending for %ds, report %ds later...", t.chatType, t.seconds, GRACE)
end

local function joinChannel(done)
  local id = GetChannelName(CHANNEL)
  if id and id > 0 then return done(id, false) end
  local join = JoinTemporaryChannel or JoinChannelByName
  join(CHANNEL)
  local tries = 0
  C_Timer.NewTicker(0.5, function(ticker)
    tries = tries + 1
    local joined = GetChannelName(CHANNEL)
    if joined and joined > 0 then
      ticker:Cancel()
      done(joined, true)
    elseif tries >= 20 then
      ticker:Cancel()
      done(nil, true)
    end
  end)
end

local function startSend(self, rest)
  if test then return self:Print("a send test is already running") end
  local kind, secs = (rest or ""):lower():match("^(%a*)%s*(%d*)")
  kind = kind ~= "" and kind or "channel"
  local nonce = ("%04x"):format(math.random(0, 65535))
  test = {seconds = math.min(300, math.max(10, tonumber(secs) or 60)), nonce = nonce, attempts = 0, results = {},
          sentAt = {}, resultOf = {}, echoes = {}, lagSum = 0, lagMax = 0, others = {}, byteEchoes = {}}
  if kind == "whisper" then
    if not selfSender then
      test = nil
      return self:Print("run /bahdb nettest send channel first: it learns the name to whisper yourself")
    end
    test.chatType, test.target = "WHISPER", selfSender
  elseif kind == "guild" then
    if not IsInGuild() then
      test = nil
      return self:Print("not in a guild")
    end
    test.chatType = "GUILD"
  elseif kind == "channel" then
    test.chatType = "CHANNEL"
    self:Print("joining channel %s...", CHANNEL)
    return joinChannel(function(id, joined)
      test.joined = joined
      if not id then
        self:Print("couldn't join channel %s (10 channels already?)", CHANNEL)
        if joined then LeaveChannelByName(CHANNEL) end
        test = nil
        return
      end
      test.target = id
      run(self)
    end)
  else
    test = nil
    return self:Print("unknown: %s (channel, whisper or guild)", kind)
  end
  run(self)
end

ns:On("CHAT_MSG_ADDON", function(self, prefix, text, _, sender)
  if prefix ~= PREFIX or not test or not test.start then return end
  local t = test
  if text:byte(1) == 1 then
    t.byteEchoes[#t.byteEchoes + 1] = {text, sender}
    return
  end
  local nonce, seq, sentTime = text:match("^D(%x+),(%d+),([%d.]+),")
  if nonce ~= t.nonce then
    tally(t.others, sender)
    return
  end
  selfSender = sender
  tally(t.echoes, t.resultOf[tonumber(seq)] or "?")
  local lag = GetTime() - tonumber(sentTime)
  t.lagSum = t.lagSum + lag
  t.lagMax = math.max(t.lagMax, lag)
end)

-- "No player named '%s' is currently playing.": stop at once (repeating it got the client disconnected).
local NOT_FOUND = ERR_CHAT_PLAYER_NOT_FOUND_S and
                    ("^" .. ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%s", ".+"))
ns:On("CHAT_MSG_SYSTEM", function(self, text)
  if test and test.start and NOT_FOUND and text:match(NOT_FOUND) then stop(self, text) end
end)

ns:AddCommand("nettest", function(self, rest)
  local sub, args = (rest or ""):match("^(%S*)%s*(.-)$")
  sub = sub:lower()
  if sub == "size" then return measureSizes(self) end
  if sub == "send" then return startSend(self, args) end
  self:Print("/bahdb nettest size | send [channel|whisper|guild] [seconds]")
end, "nettest size | send [channel|whisper|guild] [seconds] - sharing prototype measurements")
