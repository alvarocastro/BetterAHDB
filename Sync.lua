-- Price sharing between the players that have the addon: each one now and then broadcasts a few of its newest prices
-- on a hidden chat channel, and everyone puts what they hear in their history (Database.lua's AddSharedPoint).
-- No requests, no transfers: with enough players, everyone ends up with everything.
--
-- What a player sends: the newest point of each key, if it's from the recent days (its own scans' or someone else's:
-- the newest it has, never older history). First the items of its last scan, then all its keys in a shuffled order;
-- one message out of 4 is suffix variants. A key someone sent in the last REFRESH with data as new is skipped: the
-- players online share the work without talking about it.
--
-- One addon message (at most 255 bytes) is self-contained: losing one loses nothing else. Numbers are base 127
-- digits that never use byte 0 (the addon channel's only forbidden byte): continuation digits 128-254, the last
-- digit 1-127. Message: version, faction (0 Alliance, 1 Horde, 2 Neutral), then groups: ts, count, entries sorted by
-- itemID: itemID delta * 2 + 1 if a suffix variant [, number of bonus IDs, bonus IDs], min, median (0: same as min,
-- else median + 1), quantity. Prices are exact, in copper, as saved: a dear item takes a byte or two more (fewer
-- prices in that message).
-- The channel's name has the world in it (BetterAHDBnapve): one network per region and ruleset.
-- With nothing to send (all of it heard from others lately, or no prices), a player sends a message with no prices
-- instead: one group of a random ts and 0 entries (random so it can be told from the other players' own). Any
-- message tells that its sender is online; one that sent nothing for PEER_TIMEOUT is offline.
--
-- Measured on WoW Forever (NetTest.lua): a channel takes a burst of 10 messages then 1 per second per player, so a
-- message every ~20s is far from the limit.
--
-- Events (ns:Listen), for the log window (ShareLog.lua); entries are {key, {ts, min, median, qty}, status}, status
-- only on received ones: "new" (added to the history), "old" (a point that close already there) or "invalid":
--   SHARE_SENT(faction, entries, bytes)
--   SHARE_SEND_FAILED(result)
--   SHARE_RECEIVED(sender, faction, entries, added, bytes)
--   SHARE_UNREADABLE(sender, bytes)
--   SHARE_STATE()  sharing turned on or off
--   SHARE_PEERS(name, online)  a player started or stopped sending (name nil: all of them went, sharing off)
local addonName, ns = ...

local PREFIX = "BAHDB"
local VERSION = 2 -- 2: the median is the market value (ns.PriceStats); version 1 peers are ignored
local MSG_LEN = 255
local SEND_INTERVAL = 20 -- seconds between messages, +-25%
local JOIN_DELAY = 15 -- seconds after login, so the default channels (General, Trade...) keep their numbers
local REFRESH = 2 * 3600 -- a key heard this recently, with data as new as ours, isn't sent
local WALK_LIMIT = 2000 -- keys looked at per message
local CANDIDATES = 45 -- keys picked per message (what doesn't fit waits for later)
local SUFFIX_TURN = 4 -- one message out of SUFFIX_TURN starts with the suffix variants
local FUTURE = 300 -- seconds a point's ts can be ahead of our clock
local REDRAW_DELAY = 5 -- seconds between HISTORY_CHANGED for received prices
local PEER_TIMEOUT = 75 -- seconds without a message from a player until it's offline (about 3 of its messages)
local PEER_CHECK = 5 -- seconds between looks for players gone offline

local FACTIONS = {"Alliance", "Horde", "Neutral"}
local FACTION_INDEX = {Alliance = 0, Horde = 1, Neutral = 2}

C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)

-- Session stats for /bahdb share.
local stats = {sent = 0, sentPrices = 0, received = 0, receivedPrices = 0, added = 0, bad = 0, players = {}}
-- The channel sends our messages back: known by their text (the sender's name there isn't UnitName's: WoW Forever
-- names have two parts, "Name Surname").
local mine, selfSender = {}, nil
-- Players online: name -> GetTime() of their last message.
local peers = {}

-- Encoding ------------------------------------------------------------------------------------------------------------

local function putNum(out, n)
  local digits = {}
  repeat
    digits[#digits + 1] = n % 127
    n = math.floor(n / 127)
  until n == 0
  for i = #digits, 2, -1 do out[#out + 1] = string.char(128 + digits[i]) end
  out[#out + 1] = string.char(digits[1] + 1)
end

local function numBytes(n)
  local out = {}
  putNum(out, n)
  return table.concat(out)
end

-- Number at pos and the position after it; nil if the message ends or has a byte no number uses.
local function getNum(s, pos)
  local n = 0
  while true do
    local b = s:byte(pos)
    if not b or b == 255 then return end
    pos = pos + 1
    if b < 128 then return n * 127 + b - 1, pos end
    n = n * 127 + b - 128
  end
end

-- itemID and the bonus IDs of a suffix variant key ("6604:12721"), nil bonus for an item key.
local function parseKey(key)
  if type(key) == "number" then return key end
  local bonus = {}
  for b in key:gmatch(":(%d+)") do bonus[#bonus + 1] = tonumber(b) end
  return tonumber(key:match("^(%d+)")), bonus
end

-- c = {key, id, bonus, p}.
local function entryBytes(c, prevID)
  local p = c[4]
  local out = {}
  putNum(out, (c[2] - prevID) * 2 + (c[3] and 1 or 0))
  if c[3] then
    putNum(out, #c[3])
    for _, b in ipairs(c[3]) do putNum(out, b) end
  end
  putNum(out, p[2])
  putNum(out, p[3] == p[2] and 0 or p[3] + 1)
  putNum(out, p[4])
  return table.concat(out)
end

-- The message for one house's candidates: as many as fit. Returns it and the candidates in it.
local function encode(faction, cands)
  table.sort(cands, function(a, b)
    if a[4][1] ~= b[4][1] then return a[4][1] < b[4][1] end
    if a[2] ~= b[2] then return a[2] < b[2] end
    return tostring(a[1]) < tostring(b[1])
  end)
  local size = #numBytes(VERSION) + #numBytes(FACTION_INDEX[faction])
  local groups, cur, sent = {}, nil, {}
  for _, c in ipairs(cands) do
    local newGroup = not cur or cur.ts ~= c[4][1]
    local entry = entryBytes(c, newGroup and 0 or cur.prev)
    -- a group's count is one byte (up to 126 entries: more never fit)
    local extra = #entry + (newGroup and #numBytes(c[4][1]) + 1 or 0)
    if size + extra <= MSG_LEN then
      if newGroup then
        cur = {ts = c[4][1], prev = 0, entries = {}}
        groups[#groups + 1] = cur
      end
      cur.entries[#cur.entries + 1] = entry
      cur.prev = c[2]
      size = size + extra
      sent[#sent + 1] = c
    end
  end
  if #sent == 0 then return end
  local parts = {numBytes(VERSION), numBytes(FACTION_INDEX[faction])}
  for _, g in ipairs(groups) do
    parts[#parts + 1] = numBytes(g.ts)
    parts[#parts + 1] = numBytes(#g.entries)
    parts[#parts + 1] = table.concat(g.entries)
  end
  return table.concat(parts), sent
end

-- faction and a list of {key, {ts, min, median, qty}}; nil if it isn't a message of this version.
local function decode(s)
  local version, pos = getNum(s, 1)
  if version ~= VERSION then return end
  local fi
  fi, pos = getNum(s, pos)
  local faction = fi and FACTIONS[fi + 1]
  if not faction then return end
  local out = {}
  while pos <= #s do
    local ts, count
    ts, pos = getNum(s, pos)
    if not ts then return end
    count, pos = getNum(s, pos)
    if not count then return end
    local prev = 0
    for _ = 1, count do
      local x, n, minU, median, qty
      x, pos = getNum(s, pos)
      if not x then return end
      local id = prev + math.floor(x / 2)
      if id == 0 then return end
      prev = id
      local key = id
      if x % 2 == 1 then
        n, pos = getNum(s, pos)
        if not n or n == 0 or n > 10 then return end
        local bonus = {}
        for i = 1, n do
          bonus[i], pos = getNum(s, pos)
          if not bonus[i] then return end
        end
        key = id .. ":" .. table.concat(bonus, ":")
      end
      minU, pos = getNum(s, pos)
      if not minU then return end
      median, pos = getNum(s, pos)
      if not median then return end
      qty, pos = getNum(s, pos)
      if not qty then return end
      out[#out + 1] = {key, {ts, minU, median == 0 and minU or median - 1, qty}}
    end
  end
  return faction, out
end

-- What the network has --------------------------------------------------------------------------------------------
-- heard[houseKey] = {ts = key -> newest ts heard (or sent), at = key -> GetTime() of it}; this session only.

local heard = {}

local function noteHeard(houseKey, key, ts)
  local h = heard[houseKey]
  if not h then
    h = {ts = {}, at = {}}
    heard[houseKey] = h
  end
  local old = h.ts[key]
  if not old or ts >= old then h.ts[key], h.at[key] = ts, GetTime() end
end

-- The key's newest point if it's worth sending now, else nil.
local function sendable(self, houseKey, key, now)
  local p = self:NewestRecent(houseKey, key)
  if not p or p[1] < now - ns.RECENT_DAYS * ns.DAY or p[1] > now + FUTURE then return end
  local h = heard[houseKey]
  local ts = h and h.ts[key]
  if ts and ts >= p[1] and GetTime() - h.at[key] < REFRESH then return end
  return p
end

-- Picking what to send ------------------------------------------------------------------------------------------------
-- queues[houseKey][kind] (kind "items" or "suffixes") = {news = keys of the last own scan, newsPos, walk = all keys
-- shuffled, walkPos}.

local queues = {}

local function queue(houseKey, kind)
  queues[houseKey] = queues[houseKey] or {}
  local q = queues[houseKey][kind]
  if not q then
    q = {news = {}, newsPos = 1, walk = {}, walkPos = 1}
    queues[houseKey][kind] = q
  end
  return q
end

local function isKind(key, kind) return (type(key) == "number") == (kind == "items") end

local function shuffle(list)
  for i = #list, 2, -1 do
    local j = math.random(i)
    list[i], list[j] = list[j], list[i]
  end
  return list
end

-- Up to n candidates {key, itemID, bonus, point} of the kind, added to cands (cands.seen: their keys, as a key that
-- didn't fit last time is both in the news and in the walk).
local function pick(self, houseKey, kind, n, cands)
  local q = queue(houseKey, kind)
  local now = GetServerTime()
  local looked = 0
  cands.seen = cands.seen or {}
  local function try(key)
    looked = looked + 1
    if cands.seen[key] then return end
    local p = sendable(self, houseKey, key, now)
    if p then
      local id, bonus = parseKey(key)
      if id then
        cands[#cands + 1] = {key, id, bonus, p}
        cands.seen[key] = true
      end
    end
  end
  while #cands < n and q.newsPos <= #q.news and looked < WALK_LIMIT do
    try(q.news[q.newsPos])
    q.newsPos = q.newsPos + 1
  end
  local rebuilt = false
  while #cands < n and looked < WALK_LIMIT do
    if q.walkPos > #q.walk then
      if rebuilt then break end -- went through all of them
      rebuilt = true
      q.walk, q.walkPos = {}, 1
      for _, key in ipairs(self:RecentKeys(houseKey)) do
        if isKind(key, kind) then q.walk[#q.walk + 1] = key end
      end
      shuffle(q.walk)
      if #q.walk == 0 then break end
    end
    try(q.walk[q.walkPos])
    q.walkPos = q.walkPos + 1
  end
end

-- The houses of this world we have prices of.
local function houses(self)
  local list = {}
  for _, f in ipairs(FACTIONS) do
    local houseKey = self:HouseKey(f)
    if self.sv.houses[houseKey] then list[#list + 1] = f end
  end
  return list
end

-- Channel ---------------------------------------------------------------------------------------------------------

local function channelName(self) return "BetterAHDB" .. (self.world or self:WorldKey()):gsub("[^%w]", "") end

local function channelID(self)
  local id = GetChannelName(channelName(self))
  return id and id > 0 and id or nil
end

-- Not shown in the chat windows (nobody talks there).
local function hideChannel(self)
  if not ChatFrame_RemoveChannel then return end
  local name = channelName(self)
  for i = 1, NUM_CHAT_WINDOWS or 10 do
    local f = _G["ChatFrame" .. i]
    if f then ChatFrame_RemoveChannel(f, name) end
  end
end

local function joinChannel(self)
  if channelID(self) then return end
  local join = JoinTemporaryChannel or JoinChannelByName
  join(channelName(self))
  C_Timer.After(2, function() hideChannel(self) end)
end

local function leaveChannel(self)
  if channelID(self) then LeaveChannelByName(channelName(self)) end
end

-- Players online --------------------------------------------------------------------------------------------------

local function notePeer(self, name)
  local new = not peers[name]
  peers[name] = GetTime()
  if new then self:Fire("SHARE_PEERS", name, true) end
end

local function expirePeers(self)
  local now = GetTime()
  for name, at in pairs(peers) do
    if now - at > PEER_TIMEOUT then
      peers[name] = nil
      self:Fire("SHARE_PEERS", name, false)
    end
  end
end

local function clearPeers(self)
  if next(peers) then
    wipe(peers)
    self:Fire("SHARE_PEERS", nil, false)
  end
end

-- The other players online: their number and a list of {name, seconds since their last message}, newest first.
function ns:SharePeers()
  local list, now = {}, GetTime()
  for name, at in pairs(peers) do list[#list + 1] = {name, now - at} end
  table.sort(list, function(a, b) return a[2] < b[2] end)
  return #list, list
end

-- Sending -----------------------------------------------------------------------------------------------------------

local turn, houseTurn = 0, 0

-- true if the channel took it.
local function send(self, id, msg)
  local ok, r = pcall(C_ChatInfo.SendAddonMessage, PREFIX, msg, "CHANNEL", id)
  local success = Enum.SendAddonMessageResult and Enum.SendAddonMessageResult.Success or 0
  local channelThrottle = Enum.SendAddonMessageResult and Enum.SendAddonMessageResult.ChannelThrottle
  if ok and (r == nil or r == true or r == success or r == channelThrottle) then
    mine[msg] = true
    return true
  end
  self:Fire("SHARE_SEND_FAILED", tostring(r))
end

local function sendOne(self)
  local id = channelID(self)
  if not id then return joinChannel(self) end
  local list = houses(self)
  turn = turn + 1
  local kinds = turn % SUFFIX_TURN == 0 and {"suffixes", "items"} or {"items", "suffixes"}
  for _ = 1, #list do
    houseTurn = houseTurn % #list + 1
    local faction = list[houseTurn]
    local houseKey = self:HouseKey(faction)
    local cands = {}
    for _, kind in ipairs(kinds) do pick(self, houseKey, kind, CANDIDATES, cands) end
    local msg, sent = encode(faction, cands)
    if msg then
      if send(self, id, msg) then
        stats.sent, stats.sentPrices = stats.sent + 1, stats.sentPrices + #sent
        for _, c in ipairs(sent) do noteHeard(houseKey, c[1], c[4][1]) end
        local list = {}
        for i, c in ipairs(sent) do list[i] = {c[1], c[4]} end
        self:Fire("SHARE_SENT", faction, list, #msg)
      end
      -- what didn't fit goes first next time
      local inMsg = {}
      for _, c in ipairs(sent) do inMsg[c] = true end
      for _, c in ipairs(cands) do
        if not inMsg[c] then
          local q = queue(houseKey, type(c[1]) == "number" and "items" or "suffixes")
          q.news[#q.news + 1] = c[1]
        end
      end
      return
    end
  end
  -- nothing to send: online all the same
  send(self, id, numBytes(VERSION) .. numBytes(FACTION_INDEX[self:PlayerFaction()] or 2) ..
                 numBytes(math.random(127 * 127 * 127 - 1)) .. numBytes(0))
end

local timerID = 0

local function schedule(self)
  timerID = timerID + 1
  local myID = timerID
  local function tick()
    if myID ~= timerID or not self.db.share then return end
    sendOne(self)
    C_Timer.After(SEND_INTERVAL * (0.75 + math.random() * 0.5), tick)
  end
  C_Timer.After(SEND_INTERVAL * math.random(), tick)
  local function check()
    if myID ~= timerID or not self.db.share then return end
    expirePeers(self)
    C_Timer.After(PEER_CHECK, check)
  end
  C_Timer.After(PEER_CHECK, check)
end

local function start(self)
  joinChannel(self)
  schedule(self)
end

local function stop(self)
  timerID = timerID + 1
  leaveChannel(self)
  clearPeers(self)
end

-- The share setting's onChange (Core.lua): after it changed, from the options panel or /bahdb share.
function ns:ApplyShare()
  if self.db.share then start(self) else stop(self) end
  self:Fire("SHARE_STATE")
end

-- The own scan's prices go first.
ns:Listen("SCAN_DONE", function(self, houseKey, ts)
  local items, suffixes = {}, {}
  for _, key in ipairs(self:RecentKeys(houseKey)) do
    local p = self:NewestRecent(houseKey, key)
    if p and p[1] == ts then
      local list = type(key) == "number" and items or suffixes
      list[#list + 1] = key
    end
  end
  local qi, qs = queue(houseKey, "items"), queue(houseKey, "suffixes")
  qi.news, qi.newsPos = shuffle(items), 1
  qs.news, qs.newsPos = shuffle(suffixes), 1
end)

ns:Listen("LOGIN", function(self)
  if self.db.share then C_Timer.After(JOIN_DELAY, function() if self.db.share then start(self) end end) end
end)

-- Receiving -----------------------------------------------------------------------------------------------------------

local redrawPending = {}

ns:On("CHAT_MSG_ADDON", function(self, prefix, text, chatType, sender)
  if prefix ~= PREFIX or chatType ~= "CHANNEL" or not self.db.share then return end
  if mine[text] then
    mine[text], selfSender = nil, sender
    return
  end
  if sender == selfSender then return end
  notePeer(self, sender) -- online, even with a message of another version
  local ok, faction, entries = pcall(decode, text)
  if not (ok and faction) then
    stats.bad = stats.bad + 1
    self:Fire("SHARE_UNREADABLE", sender, #text)
    return
  end
  if #entries == 0 then return end -- nothing to send, online
  local houseKey = self:HouseKey(faction)
  local now = GetServerTime()
  local added = 0
  for _, e in ipairs(entries) do
    local key, p = e[1], e[2]
    local valid = p[1] >= now - ns.RECENT_DAYS * ns.DAY and p[1] <= now + FUTURE and p[4] > 0 and
                    (p[2] == 0 or p[3] >= p[2])
    e[3] = "invalid"
    if valid then
      noteHeard(houseKey, key, p[1])
      e[3] = self:AddSharedPoint(houseKey, key, p) and "new" or "old"
      if e[3] == "new" then added = added + 1 end
    end
  end
  self:Fire("SHARE_RECEIVED", sender, faction, entries, added, #text)
  stats.received, stats.receivedPrices, stats.added = stats.received + 1, stats.receivedPrices + #entries,
                                                      stats.added + added
  if not stats.players[sender] then
    stats.players[sender] = true
    stats.players[#stats.players + 1] = sender
  end
  if added > 0 and not redrawPending[houseKey] then
    redrawPending[houseKey] = true
    C_Timer.After(REDRAW_DELAY, function()
      redrawPending[houseKey] = nil
      self:Fire("HISTORY_CHANGED", houseKey)
    end)
  end
end)

-- Status and command --------------------------------------------------------------------------------------------

function ns:ShareStatus()
  if not self.db.share then return "sharing off (/bahdb share on)" end
  local id = channelID(self)
  local channel = channelName(self) .. (id and (" (" .. id .. ")") or " (not joined yet)")
  local online = self:SharePeers()
  return ("channel %s; %d other %s online; this session: sent %d messages (%s prices), received %d messages " ..
           "(%s prices, %s new in the history) from %d players%s"):format(channel, online,
         online == 1 and "player" or "players", stats.sent, self:Num(stats.sentPrices), stats.received,
         self:Num(stats.receivedPrices), self:Num(stats.added), #stats.players,
         stats.bad > 0 and (", %d unreadable"):format(stats.bad) or "")
end

ns:AddCommand("share", function(self, rest)
  rest = (rest or ""):lower()
  if rest == "debug" then return self:ToggleShareLog() end
  if rest == "on" or rest == "off" then
    self:SetSetting(addonName, "share", rest == "on")
    return self:Print("price sharing %s", self.db.share and "on" or "off")
  end
  self:Print("price sharing: %s", self:ShareStatus())
end, "share [on|off|debug] - share prices with other players of the addon (status without arguments; debug: " ..
     "window with the messages)")
