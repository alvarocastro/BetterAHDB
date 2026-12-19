-- Full AH scan with the replicate list, as Auctionator's full scan, but read while it downloads:
--   1. C_AuctionHouse.ReplicateItems() asks the server for every auction of the open house.
--   2. The entries come in blocks of 1024 (GetNumReplicateItems grows by 3-5 blocks a second, ~240K entries take
--      ~58s); an entry keeps its index and content once there. They're read as they come, for up to BUDGET_MS each
--      frame, so by the end of the download the reading is done too.
--   3. The download is over when the count stops being a multiple of 1024 (the last block is partial) and hasn't grown
--      for SETTLE s, or (an exact multiple, or a server that stopped sending) hasn't grown for STALL s.
-- REPLICATE_ITEM_LIST_UPDATE doesn't say the data is complete: it fires whenever item info of an entry loads, so as
-- soon as anything reads entries during the download (we do, so might another addon) it comes early. A scan that took
-- it as the end saved 90K of 240K auctions. Not used.
-- Reading for a time per frame, not a fixed count (Auctionator reads 250): at 35 fps 235K entries took 27s that way,
-- of which 1.7s was reading.
-- Unlike Auctionator we key prices by itemID, which GetReplicateItemInfo always returns even while hasAllInfo is
-- false, so there's no waiting for item data (Auctionator needs the item links for its item level keys). Only random
-- suffix gear needs links: weapons and armor keep theirs, completed after the itemID prices are saved (Suffix.lua).
--
-- WoW Forever facts: ~240K entries (December 2026; ~85K per AHDB's older notes), the replicate list emptied the moment
-- the AH closes (whatever was read is lost: no partial scan is saved), one ReplicateItems per 15 min per game client
-- (a request inside that window is silently ignored: no event ever comes). The limit survives /reload and switching
-- characters but not a game restart, so the last scan time lives in a console variable, which lasts exactly as long as
-- the game client.
--
-- TODO: the replicate list misses part of the commodities' auctions (8-20% of the quantity of Linen Cloth, Copper
-- Bar... per AHDB). An empty browse query paged to the end (Auctionator's other scan, C_AuctionHouse.SendBrowseQuery
-- + RequestMoreBrowseResults) has every item's total quantity and min price: use it to correct commodities.
local _, ns = ...

local COOLDOWN = 15 * 60
local BUDGET_MS = ns.FRAME_BUDGET_MS -- reading time per frame (Util.lua)
local CHUNK = 100 -- entries read between checks of the time
local DATA_WAIT = 180 -- seconds to wait for the first entries before giving up
local BLOCK = 1024 -- entries per block of the download
local SETTLE = 2 -- seconds without growth, after a partial block, before the download counts as complete
local STALL = 20 -- seconds without growth before it counts as complete anyway
local LAST_SCAN_CVAR = "betterAHDBLastScan"
ns.SCAN_DATA_WAIT = DATA_WAIT

-- Events fired for the UI (ns:Listen):
--   SCAN_STATE(state)                         state changed (see ns.scanState)
--   SCAN_PROGRESS(read, total, expected)      reading the replicate entries: total = there so far, expected = about
--                                             how many there'll be (the house's last own scan's count; 0: none)
--   SCAN_LINKS(pass, missing, gear)           completing the gear's links (Suffix.lua), after each pass
--   SCAN_DONE(houseKey, ts, stats)            stats = {auctions, items, variants, seconds, itemKeys, suffixKeys}
--   SCAN_FAILED(why)
--   SCAN_TRACE(kind, ...)                     timings for the scan debug log (ScanLog.lua, debug on)

-- nil (idle), "waiting" (requested, no entries yet), "reading" (reading them as they come), "saving" (the itemID
-- prices; the replicate data isn't needed any more), "links" (completing the gear's links, Suffix.lua) or "saving"
-- again (the suffix prices)
ns.scanState = nil
ns.ahOpen = false
ns.ahFaction = nil -- faction of the open house: "Alliance", "Horde" or "Neutral"

local scanID = 0 -- bumped by every scan start / abort, so stale timers and batches stop

ns:Listen("LOGIN", function()
  if not C_CVar.GetCVar(LAST_SCAN_CVAR) then C_CVar.RegisterCVar(LAST_SCAN_CVAR, "0") end
end)

function ns:ScanCooldownLeft()
  local last = tonumber(C_CVar.GetCVar(LAST_SCAN_CVAR)) or 0
  return math.max(0, COOLDOWN - (GetServerTime() - last))
end

function ns:ScanStatusText()
  if self.scanState then return "full scan in progress" end
  local left = self:ScanCooldownLeft()
  if left == 0 then return "full scan ready" end
  return ("next full scan in %d:%02d"):format(math.floor(left / 60), left % 60)
end

function ns:CanScan() return self.ahOpen and not self.scanState and self:ScanCooldownLeft() == 0 end

local function setState(self, state)
  self.scanState = state
  self:Fire("SCAN_STATE", state)
end

function ns:AbortScan(why)
  if not self.scanState then return end
  scanID = scanID + 1
  setState(self, nil)
  self:Print("scan aborted: %s", why)
  self:Fire("SCAN_FAILED", why)
end

-- force: ignore our cooldown (the server's still applies, a request too soon just gets no answer).
function ns:StartScan(force)
  if not self.ahOpen then
    self:Print("open the auction house first (%s)", self:ScanStatusText())
    return
  end
  if self.scanState then
    self:Print("a scan is already in progress")
    return
  end
  local left = self:ScanCooldownLeft()
  if left > 0 and not force then
    self:Print("one full scan per 15 min: %d:%02d left (/bahdb scan force to try anyway)", math.floor(left / 60),
               left % 60)
    return
  end

  scanID = scanID + 1
  local id = scanID
  C_CVar.SetCVar(LAST_SCAN_CVAR, tostring(GetServerTime()))
  local last = self:LastScan(self:HouseKey(self.ahFaction))
  self.scan = {house = self:HouseKey(self.ahFaction), faction = self.ahFaction, start = GetTime(),
               expected = last and last[2] or 0}
  setState(self, "waiting")
  self:Print("full scan of the %s auction house started...", self.ahFaction)
  -- entries already there (an earlier request's, the AH still open) aren't this scan's: wait for the count to change
  local stale = C_AuctionHouse.GetNumReplicateItems()
  C_AuctionHouse.ReplicateItems()
  self:ReadReplicate(id, stale)

  C_Timer.After(DATA_WAIT, function()
    if id == scanID and self.scanState == "waiting" then
      self:AbortScan(("no data after %ds (throttled by the server?)"):format(DATA_WAIT))
    end
  end)
end

-- Reads the replicate entries as they download, grouped by itemID, BUDGET_MS per frame, then records them.
-- stale: the count before the request (0 unless an earlier request's entries are still there).
function ns:ReadReplicate(id, stale)
  local scan = self.scan
  if stale == 0 then stale = nil end
  local byItem, auctions = {}, 0
  local gear = {n = 0, idx = {}, count = {}, buyout = {}, key = {}} -- see Suffix.lua
  local i, n, grew = 0, 0, GetTime()
  -- entry order, for the scan log: is the list sorted (or grouped) by itemID? (a cut scan could keep the items read)
  local order = {prev = nil, runs = 0, descents = 0, blockDescents = 0}

  local function read(idx)
    -- name, texture, count, qualityID, usable, level, levelType, minBid, minIncrement, buyoutPrice, bidAmount,
    -- highBidder, bidderFullName, owner, ownerFullName, saleStatus, itemID, hasAllInfo
    local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(idx)
    if not itemID then return end
    if itemID ~= order.prev then
      order.runs = order.runs + 1
      if order.prev and itemID < order.prev then
        order.descents = order.descents + 1
        if idx % BLOCK == 0 then order.blockDescents = order.blockDescents + 1 end
      end
      order.prev = itemID
    end
    count = (count and count > 0) and count or 1
    local t = byItem[itemID]
    if not t then
      t = {qty = 0, units = {}}
      byItem[itemID] = t
    end
    t.qty = t.qty + count
    if buyout and buyout > 0 then t.units[#t.units + 1] = {math.floor(buyout / count), count} end
    auctions = auctions + 1
    if self:IsGear(itemID) then
      local k = gear.n + 1
      gear.n = k
      gear.idx[k], gear.count[k], gear.buyout[k] = idx, count, buyout or 0
      local link = C_AuctionHouse.GetReplicateItemLink(idx) -- nil while the item info loads
      if link then gear.key[k] = self:SuffixKey(link) or false end
    end
  end

  local finish

  local function step()
    if id ~= scanID then return end -- aborted (AH closed...)
    local now = GetTime()
    local count = C_AuctionHouse.GetNumReplicateItems()
    if stale then
      if count == stale then return C_Timer.After(0.2, step) end
      stale = nil
    end
    if count > n then
      n, grew = count, now
      if self.scanState == "waiting" then setState(self, "reading") end
    end
    if i < n then
      local t0 = debugprofilestop()
      repeat
        local last = math.min(i + CHUNK, n) - 1
        for idx = i, last do read(idx) end
        i = last + 1
      until i >= n or debugprofilestop() - t0 >= BUDGET_MS
      self:Fire("SCAN_TRACE", "batch", i, n, debugprofilestop() - t0)
      self:Fire("SCAN_PROGRESS", i, n, scan.expected)
    end
    if i < n then return C_Timer.After(0, step) end
    -- caught up: wait for more, or the download is over
    local quiet = now - grew
    if n > 0 and ((n % BLOCK ~= 0 and quiet >= SETTLE) or quiet >= STALL) then return finish() end
    C_Timer.After(n > 0 and 0.1 or 0.2, step)
  end

  function finish()
    self:Fire("SCAN_TRACE", "order", order.runs, order.descents, order.blockDescents, grew)
    local ts = GetServerTime()
    local function trace(kind) return function(...) self:Fire("SCAN_TRACE", kind, ...) end end
    -- the replicate data isn't needed for the itemID prices: closing the AH from here on doesn't lose them
    setState(self, "saving")
    self:RecordScan(scan.house, ts, auctions, byItem, function(itemKeys)
      -- the itemID prices are saved: closing the AH from here on only loses the suffixes of links still missing
      setState(self, "links")
      self:CompleteLinks(gear, function(noLink)
        setState(self, "saving")
        self:RecordSuffixes(scan.house, ts, self:GroupSuffixes(gear), function(suffixKeys)
          local stats = {auctions = auctions, items = #itemKeys, variants = #suffixKeys,
                         seconds = GetTime() - scan.start, itemKeys = itemKeys, suffixKeys = suffixKeys}
          setState(self, nil)
          self:Print("scan done in %.0fs: %d auctions, %d items, %d suffix variants", stats.seconds, auctions,
                     stats.items, stats.variants)
          if noLink > 0 then self:Debug("%d gear auctions without a link: no suffix price", noLink) end
          local t0 = debugprofilestop()
          self:Fire("SCAN_DONE", scan.house, ts, stats)
          self:Fire("SCAN_TRACE", "listeners", debugprofilestop() - t0, self.listenerMs)
        end, trace("suffixes"))
      end)
    end, trace("recorded"))
  end

  step()
end

-- Trial (starter) accounts can't use the auction house: a scan would only time out.
local function limitedAccount()
  return (IsTrialAccount and IsTrialAccount()) or (IsVeteranTrialAccount and IsVeteranTrialAccount()) or
           (GameLimitedMode_IsActive and GameLimitedMode_IsActive())
end

ns:On("AUCTION_HOUSE_SHOW", function(self)
  if limitedAccount() then return end
  self.ahOpen = true
  -- faction auctioneers belong to Alliance or Horde, the goblin (neutral) ones to neither
  self.ahFaction = UnitFactionGroup("npc") or "Neutral"
  if not AuctionHouseFrame then C_AddOns.LoadAddOn("Blizzard_AuctionHouseUI") end
  self:Fire("AH_SHOW")
  if self.db.autoScan and not IsShiftKeyDown() and self:CanScan() then self:StartScan() end
end)

ns:On("AUCTION_HOUSE_CLOSED", function(self)
  if not self.ahOpen then return end -- the event fires twice
  self.ahOpen = false
  -- the replicate data goes away with the AH: a download stops there (lost: the auctions come in no order, no item is
  -- complete); while completing links the scan ends with the links it has; saving doesn't need it
  local st = self.scanState
  if st == "waiting" or st == "reading" then self:AbortScan("auction house closed") end
  self.ahFaction = nil
  self:Fire("AH_CLOSED")
end)

ns:AddCommand("scan", function(self, rest) self:StartScan(rest == "force") end,
              "scan [force] - full AH scan (AH open, once per 15 min)")
ns:AddCommand("status", function(self)
  self:Print(self:ScanStatusText())
  local own = self:PlayerFaction()
  for _, faction in ipairs(own == "Neutral" and {own} or {own, "Neutral"}) do
    local last = self:LastScan(self:HouseKey(faction))
    if last then
      self:Print("%s AH: last scan %s ago, %d auctions, %d items", faction, self:Age(last[1]), last[2], last[3])
    end
  end
end, "status - cooldown and last scans")
