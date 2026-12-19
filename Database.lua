-- Price history per auction house, saved in BetterAHDBDB.houses[houseKey]:
--   recent[key] = "ts,min,median,qty ts,min,median,qty ..."  every scan that saw the item, oldest first, over the
--       recent days: the days of the house's last RECENT_SCANS scans, at most RECENT_DAYS days (today included)
--   daily[key] = "ts,min,median,qty,scans ..."  one entry per older day, kept DAILY_DAYS days: ts of the day's last
--       scan, lowest min, median of the scans' medians, average quantity, number of scans
--   scans = list of {ts, auctions, items}, newest last
--   compacted = {cutoff, oldest} days of the last compaction (nothing to move while they stay the same)
-- key: itemID (random suffix gear: all its suffixes together) or "itemID:bonusIDs" (one suffix variant, Suffix.lua).
-- Prices are unit buyouts in copper (min and median 0 when the item only had bids); "median" is the market value
-- (median of the cheapest 25% of the units listed, see ns.PriceStats). Days are UTC days of server time.
-- Kept as strings rather than tables, as AHDB does: much smaller saved variables, faster to load.
local _, ns = ...

local RECENT_SCANS = 30
local RECENT_DAYS = 7
local DAILY_DAYS = 180
local MAX_SCANS = 100
local DAY = 86400

ns.DAY = DAY
ns.DAILY_DAYS = DAILY_DAYS
ns.RECENT_DAYS = RECENT_DAYS

local function day(ts) return math.floor(ts / DAY) end

-- Encoding ------------------------------------------------------------------------------------------------------------

local function point(s)
  local p = {}
  for v in s:gmatch("[^,]+") do p[#p + 1] = tonumber(v) end
  return p
end

local function decode(s)
  local list = {}
  for p in (s or ""):gmatch("%S+") do list[#list + 1] = point(p) end
  return list
end

-- %.0f, not %d: the client's %d is 32 bits and a price can be higher (a 1M gold listing is 10^10 copper).
local function encodePoint(p)
  local f = {}
  for i, v in ipairs(p) do f[i] = ("%.0f"):format(v) end
  return table.concat(f, ",")
end

local function store(t, key, list)
  if #list == 0 then
    t[key] = nil
    return
  end
  local parts = {}
  for i, p in ipairs(list) do parts[i] = encodePoint(p) end
  t[key] = table.concat(parts, " ")
end

-- Stats ---------------------------------------------------------------------------------------------------------------

-- Lower median of the non-zero values, 0 if none.
function ns:Median(values)
  local v = {}
  for _, x in ipairs(values) do if x > 0 then v[#v + 1] = x end end
  if #v == 0 then return 0 end
  table.sort(v)
  return v[math.floor((#v + 1) / 2)]
end

local function lowest(a, b)
  if a == 0 or (b > 0 and b < a) then return b end
  return a
end

-- One {ts, min, median, qty, scans} per day of the scan points (oldest first).
local function rollup(points)
  local days, i = {}, 1
  while i <= #points do
    local d = day(points[i][1])
    local minU, meds, qty, n, ts = 0, {}, 0, 0, 0
    while i <= #points and day(points[i][1]) == d do
      local p = points[i]
      minU = lowest(minU, p[2])
      meds[#meds + 1] = p[3]
      qty, n, ts = qty + p[4], n + 1, p[1]
      i = i + 1
    end
    days[#days + 1] = {ts, minU, ns:Median(meds), math.floor(qty / n + 0.5), n}
  end
  return days
end

-- Two daily lists merged by day, oldest first (a day in both: lowest min, median of the one with more scans, scan
-- weighted quantity, scans added).
local function mergeDaily(a, b)
  if #b == 0 then return a end
  if #a == 0 then return b end
  local byDay, days = {}, {}
  for _, list in ipairs({a, b}) do
    for _, p in ipairs(list) do
      local d = day(p[1])
      local q = byDay[d]
      if not q then
        byDay[d] = p
        days[#days + 1] = d
      else
        local n = q[5] + p[5]
        byDay[d] = {math.max(q[1], p[1]), lowest(q[2], p[2]), q[5] >= p[5] and q[3] or p[3],
                    math.floor((q[4] * q[5] + p[4] * p[5]) / n + 0.5), n}
      end
    end
  end
  table.sort(days)
  local out = {}
  for i, d in ipairs(days) do out[i] = byDay[d] end
  return out
end

-- Houses --------------------------------------------------------------------------------------------------------------

function ns:House(houseKey)
  local h = self.sv.houses[houseKey]
  if not h then
    h = {recent = {}, daily = {}, scans = {}}
    self.sv.houses[houseKey] = h
  end
  return h
end

local function savedHouse(self, houseKey) return self.sv and self.sv.houses[houseKey] end

-- First day kept as single scans: the last RECENT_SCANS scans' days, at most RECENT_DAYS days.
local function recentStart(house, now)
  local first = day(now) - RECENT_DAYS + 1
  local scans = house.scans
  if #scans >= RECENT_SCANS then first = math.max(first, day(scans[#scans - RECENT_SCANS + 1][1])) end
  return first
end

-- Recording -----------------------------------------------------------------------------------------------------------

local function lastTs(s) return s and tonumber(ns.LastPoint(s):match("^(%d+)")) end

-- Puts p (enc: it encoded) in the key's recent list, oldest first (a shared point can be newer than a scan, by the
-- clocks' difference).
local function insertPoint(recent, key, p, enc)
  local s = recent[key]
  local last = lastTs(s)
  if not last or last <= p[1] then
    recent[key] = s and (s .. " " .. (enc or encodePoint(p))) or (enc or encodePoint(p))
    return
  end
  local list = decode(s)
  local at = #list + 1
  for i, q in ipairs(list) do
    if q[1] > p[1] then
      at = i
      break
    end
  end
  table.insert(list, at, p)
  store(recent, key, list)
end

-- Saves a scan's points: byKey = key -> {qty = n, units = {{unitPrice, quantity}, ...}} (see Scan.lua). The slow part
-- (sorting the units, encoding) runs ns.FRAME_BUDGET_MS per frame; the points are then written all in one frame, so the
-- saved history never has part of a scan (a /reload in between loses the scan, as it would have before it). onTrace,
-- optional: onTrace(prepareMs, frames, writeMs). done(keys): the keys saved.
local function savePoints(self, houseKey, ts, byKey, done, onTrace)
  local keys = {}
  for key in pairs(byKey) do keys[#keys + 1] = key end
  local points, encoded, i, cpu, frames = {}, {}, 1, 0, 0
  local function step()
    local t0 = debugprofilestop()
    frames = frames + 1
    while i <= #keys and debugprofilestop() - t0 < ns.FRAME_BUDGET_MS do
      local t = byKey[keys[i]]
      local minU, median = self:PriceStats(t.units)
      local p = {ts, minU, median, t.qty}
      points[i], encoded[i] = p, encodePoint(p)
      i = i + 1
    end
    cpu = cpu + debugprofilestop() - t0
    if i <= #keys then return C_Timer.After(0, step) end
    local t1 = debugprofilestop()
    local recent = self:House(houseKey).recent
    for k, key in ipairs(keys) do insertPoint(recent, key, points[k], encoded[k]) end
    if onTrace then onTrace(cpu, frames, debugprofilestop() - t1) end
    done(keys)
  end
  step()
end

-- The itemIDs of a scan, and the scan in the scans list. done(itemIDs).
function ns:RecordScan(houseKey, ts, auctions, byItem, done, onTrace)
  savePoints(self, houseKey, ts, byItem, function(keys)
    local scans = self:House(houseKey).scans
    scans[#scans + 1] = {ts, auctions, #keys}
    while #scans > MAX_SCANS do table.remove(scans, 1) end
    done(keys)
  end, onTrace)
end

-- The suffix variants of a scan. done(suffix keys).
function ns:RecordSuffixes(houseKey, ts, byKey, done, onTrace) savePoints(self, houseKey, ts, byKey, done, onTrace) end

-- Deletes the scan at ts from every house (its points in recent and its entry in scans), for a scan that saved part of
-- the auctions as if it were all of them. Returns the number of points and scans removed.
function ns:DropScan(ts)
  local points, scans = 0, 0
  local mark = ("%.0f,"):format(ts)
  for houseKey, house in pairs(self.sv.houses) do
    for key, s in pairs(house.recent) do
      if s:find(mark, 1, true) then
        local list, kept = decode(s), {}
        for _, p in ipairs(list) do
          if p[1] == ts then points = points + 1 else kept[#kept + 1] = p end
        end
        if #kept < #list then store(house.recent, key, kept) end
      end
    end
    for i = #house.scans, 1, -1 do
      if house.scans[i][1] == ts then
        table.remove(house.scans, i)
        scans = scans + 1
      end
    end
    self:Fire("HISTORY_CHANGED", houseKey)
  end
  return points, scans
end

ns:AddCommand("dropscan", function(self, rest)
  local ts = tonumber(rest)
  if not ts then return self:Print("usage: /bahdb dropscan <scan time, as saved in the scans list>") end
  local points, scans = self:DropScan(ts)
  self:Print("dropped the scan of %s: %d prices, %d scan entries", date("%d/%m %H:%M", ts), points, scans)
end, "dropscan <ts> - delete a scan that saved partial data")

-- Deletes the price history of every house: own scans and prices from other players (settings and the Crafting
-- plugin's merchant prices stay). Not while a scan is saving into it.
function ns:WipeData()
  if self.scanState then return self:Print("a scan is in progress: delete the data once it's done") end
  local keys = {}
  for houseKey in pairs(self.sv.houses) do keys[#keys + 1] = houseKey end
  wipe(self.sv.houses)
  for _, houseKey in ipairs(keys) do self:Fire("HISTORY_CHANGED", houseKey) end
  self:Print("deleted all price data")
end

StaticPopupDialogs.BETTERAHDB_WIPE = {
  text = "Delete all BetterAHDB price data?\n\nEvery scan and every price received from other players, for all "
    .. "auction houses. This can't be undone.",
  button1 = "Delete",
  button2 = CANCEL,
  OnAccept = function() ns:WipeData() end,
  showAlert = true,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
  preferredIndex = 3,
}

function ns:ConfirmWipe() StaticPopup_Show("BETTERAHDB_WIPE") end

ns:AddCommand("wipe", function(self) self:ConfirmWipe() end, "wipe - delete all price data")

-- Shared prices (Sync.lua) --------------------------------------------------------------------------------------------
-- Other players' prices go into the same history as the own scans' (not in scans: that's the own scans' list). At
-- most one point every SHARED_GAP per key, so many players scanning don't grow the saved data much past what one
-- player scanning often would.

local SHARED_GAP = 3 * 3600

-- Adds a {ts, min, median, qty} received from another player, unless the key has a point less than SHARED_GAP from
-- it or it's older than the recent days. True if added.
function ns:AddSharedPoint(houseKey, key, p)
  local house = self:House(houseKey)
  if day(p[1]) < recentStart(house, GetServerTime()) then return false end
  local s = house.recent[key]
  if s then
    for ts in s:gmatch("(%d+)[^%s]*") do
      if math.abs(tonumber(ts) - p[1]) < SHARED_GAP then return false end
    end
  end
  insertPoint(house.recent, key, p)
  return true
end

-- The key's newest point of the recent days {ts, min, median, qty}, nil if none.
function ns:NewestRecent(houseKey, key)
  local h = savedHouse(self, houseKey)
  local p = h and h.recent[key] and ns.LastPoint(h.recent[key])
  return p and point(p)
end

-- Every key with points in the recent days (unordered).
function ns:RecentKeys(houseKey)
  local h = savedHouse(self, houseKey)
  local keys = {}
  if h then
    for key in pairs(h.recent) do keys[#keys + 1] = key end
  end
  return keys
end

-- Compaction ----------------------------------------------------------------------------------------------------------
-- Rolls the scans of the days before the recent ones into daily entries and drops daily entries older than DAILY_DAYS,
-- ns.FRAME_BUDGET_MS per frame (a house has thousands of keys), starting the frame after the call. Only runs when the
-- cutoff days moved since the last time.

local compacting = {}

function ns:CompactHouse(houseKey)
  local house = savedHouse(self, houseKey)
  if not house or compacting[houseKey] then return end
  local now = GetServerTime()
  local cutoff, oldest = recentStart(house, now), day(now) - DAILY_DAYS + 1
  local c = house.compacted
  if c and c[1] == cutoff and c[2] == oldest then return end
  compacting[houseKey] = true
  local start = GetTime()

  local keys = {}
  for key in pairs(house.recent) do keys[#keys + 1] = key end
  local dailyKeys -- listed once the recent ones are rolled (new daily entries included)
  local i, j, rolled, trimmed = 1, 1, 0, 0

  local function step()
    local t0 = debugprofilestop()
    while i <= #keys and debugprofilestop() - t0 < ns.FRAME_BUDGET_MS do
      local key = keys[i]
      i = i + 1
      local s = house.recent[key]
      local first = s and tonumber(s:match("^(%d+)"))
      if first and day(first) < cutoff then
        local keep, old = {}, {}
        for _, p in ipairs(decode(s)) do
          if day(p[1]) < cutoff then
            old[#old + 1] = p
          else
            keep[#keep + 1] = p
          end
        end
        store(house.daily, key, mergeDaily(decode(house.daily[key]), rollup(old)))
        store(house.recent, key, keep)
        rolled = rolled + 1
      end
    end
    if i <= #keys then
      C_Timer.After(0, step)
      return
    end

    if not dailyKeys then
      dailyKeys = {}
      for key in pairs(house.daily) do dailyKeys[#dailyKeys + 1] = key end
    end
    while j <= #dailyKeys and debugprofilestop() - t0 < ns.FRAME_BUDGET_MS do
      local key = dailyKeys[j]
      j = j + 1
      local s = house.daily[key]
      local first = s and tonumber(s:match("^(%d+)"))
      if first and day(first) < oldest then
        local keep = {}
        for _, p in ipairs(decode(s)) do if day(p[1]) >= oldest then keep[#keep + 1] = p end end
        store(house.daily, key, keep)
        trimmed = trimmed + 1
      end
    end
    if j <= #dailyKeys then
      C_Timer.After(0, step)
      return
    end

    house.compacted = {cutoff, oldest}
    compacting[houseKey] = nil
    self:Debug("%s history: %d keys rolled into days, %d trimmed, in %.1fs", houseKey, rolled, trimmed,
               GetTime() - start)
    self:Fire("HISTORY_CHANGED", houseKey)
  end
  C_Timer.After(0, step)
end

-- Reading -------------------------------------------------------------------------------------------------------------

-- Latest {ts, min, median, qty} of the key at that house (last scan that saw it, else its last day), nil if never seen.
function ns:LastPrice(key, houseKey)
  local h = savedHouse(self, houseKey)
  if not h then return end
  local s = h.recent[key] or h.daily[key]
  local p = s and ns.LastPoint(s)
  return p and point(p)
end

-- Every scan point {ts, min, median, qty} of the recent days, oldest first.
function ns:RecentHistory(key, houseKey)
  local h = savedHouse(self, houseKey)
  return decode(h and h.recent[key])
end

-- {ts, min, median, qty, scans} per day, oldest first, up to today (the recent scans rolled up on the fly).
function ns:DailyHistory(key, houseKey)
  local h = savedHouse(self, houseKey)
  if not h then return {} end
  return mergeDaily(decode(h.daily[key]), rollup(decode(h.recent[key])))
end

-- Typical prices over the last `days` days: median of the days' lowest prices, median of their medians, and how many
-- days had a buyout. Cached until the history changes.
local typical = {}
function ns:Typical(key, houseKey, days)
  local ck = houseKey .. "|" .. key .. "|" .. days
  local c = typical[ck]
  if not c then
    local from = day(GetServerTime()) - days + 1
    local mins, meds = {}, {}
    for _, p in ipairs(self:DailyHistory(key, houseKey)) do
      if day(p[1]) >= from and p[3] > 0 then
        mins[#mins + 1] = p[2]
        meds[#meds + 1] = p[3]
      end
    end
    c = {self:Median(mins), self:Median(meds), #meds}
    typical[ck] = c
  end
  return c[1], c[2], c[3]
end

function ns:LastScan(houseKey)
  local h = savedHouse(self, houseKey)
  return h and h.scans[#h.scans]
end

ns:Listen("SCAN_DONE", function(self, houseKey)
  wipe(typical)
  self:CompactHouse(houseKey)
end)
ns:Listen("HISTORY_CHANGED", function() wipe(typical) end)

-- Houses saved before the history (items / suffixes: last price only, as tables) get it as their first scan point.
ns:Listen("LOADED", function(self)
  for _, h in pairs(self.sv.houses) do
    h.recent, h.daily, h.scans = h.recent or {}, h.daily or {}, h.scans or {}
    for _, old in ipairs({h.items or {}, h.suffixes or {}}) do
      for key, p in pairs(old) do
        if type(p) == "table" and not h.recent[key] then h.recent[key] = encodePoint(p) end
      end
    end
    h.items, h.suffixes = nil, nil
  end
end)

-- Old days roll over even without scanning: once per session, shortly after login.
ns:Listen("LOGIN", function(self)
  C_Timer.After(5, function()
    for houseKey in pairs(self.sv.houses) do self:CompactHouse(houseKey) end
  end)
end)
