-- Full AH scan, the way Auctionator's full scan does it on the modern AH:
--   1. C_AuctionHouse.ReplicateItems() asks the server for every auction of the open house.
--   2. REPLICATE_ITEM_LIST_UPDATE says the data is there (it fires again many times as item info loads: only the
--      first one matters).
--   3. The entries (indexes 0..n-1) are read in small batches, one batch per frame, so the game doesn't freeze.
-- Unlike Auctionator we key prices by itemID, which GetReplicateItemInfo always returns even while hasAllInfo is
-- false, so there's no waiting for item data (Auctionator needs the item links for its item level keys). Only random
-- suffix gear needs links: weapons and armor keep theirs, completed after the itemID prices are saved (Suffix.lua).
--
-- WoW Forever facts (from AHDB's notes): ~85K entries, data after ~10s, one ReplicateItems per 15 min per game client
-- (a request inside that window is silently ignored: no event ever comes). The limit survives /reload and switching
-- characters but not a game restart, so the last scan time lives in a console variable, which lasts exactly as long as
-- the game client.
--
-- TODO: the replicate list misses part of the commodities' auctions (8-20% of the quantity of Linen Cloth, Copper
-- Bar... per AHDB). An empty browse query paged to the end (Auctionator's other scan, C_AuctionHouse.SendBrowseQuery
-- + RequestMoreBrowseResults) has every item's total quantity and min price: use it to correct commodities.
local _, ns = ...

local COOLDOWN = 15 * 60
local BATCH = 250 -- entries read per frame (Auctionator's step)
local DATA_WAIT = 120 -- seconds to wait for the replicate data before giving up
local LAST_SCAN_CVAR = "betterAHDBLastScan"
ns.SCAN_DATA_WAIT = DATA_WAIT

-- Events fired for the UI (ns:Listen):
--   SCAN_STATE(state)                         state changed (see ns.scanState)
--   SCAN_PROGRESS(read, total)                reading the replicate entries
--   SCAN_LINKS(try, maxTries, missing, gear)  completing the gear's links (Suffix.lua)
--   SCAN_DONE(houseKey, ts, stats)            stats = {auctions, items, variants, seconds}
--   SCAN_FAILED(why)

-- nil (idle), "waiting" (requested, no data yet), "reading" or "links" (completing the gear's links, Suffix.lua)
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
  self.scan = {house = self:HouseKey(self.ahFaction), faction = self.ahFaction, start = GetTime()}
  setState(self, "waiting")
  self:Print("full scan of the %s auction house started...", self.ahFaction)
  C_AuctionHouse.ReplicateItems()

  C_Timer.After(DATA_WAIT, function()
    if id == scanID and self.scanState == "waiting" then
      self:AbortScan(("no data after %ds (throttled by the server?)"):format(DATA_WAIT))
    end
  end)
end

ns:On("REPLICATE_ITEM_LIST_UPDATE", function(self)
  if self.scanState ~= "waiting" then return end
  setState(self, "reading")
  self:ReadReplicate(scanID)
end)

-- Groups the replicate entries by itemID, BATCH per frame, then records them.
function ns:ReadReplicate(id)
  local n = C_AuctionHouse.GetNumReplicateItems()
  local scan = self.scan
  self:Debug("replicate data after %.1fs: %d entries", GetTime() - scan.start, n)
  local byItem, auctions = {}, 0
  local gear = {n = 0, idx = {}, count = {}, buyout = {}, link = {}}
  local i = 0

  local function step()
    if id ~= scanID then return end -- aborted (AH closed...)
    local last = math.min(i + BATCH, n) - 1
    for idx = i, last do
      -- name, texture, count, qualityID, usable, level, levelType, minBid, minIncrement, buyoutPrice, bidAmount,
      -- highBidder, bidderFullName, owner, ownerFullName, saleStatus, itemID, hasAllInfo
      local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(idx)
      if itemID then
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
          gear.link[k] = C_AuctionHouse.GetReplicateItemLink(idx) -- nil while the item info loads
        end
      end
    end
    i = last + 1
    self:Fire("SCAN_PROGRESS", i, n)
    if i < n then
      C_Timer.After(0, step)
      return
    end
    local ts = GetServerTime()
    local nItems = self:RecordScan(scan.house, ts, auctions, byItem)
    -- the itemID prices are saved: closing the AH from here on only loses the suffixes of links still missing
    setState(self, "links")
    self:CompleteLinks(gear, function(noLink)
      local variants = self:RecordSuffixes(scan.house, ts, self:GroupSuffixes(gear))
      local stats = {auctions = auctions, items = nItems, variants = variants, seconds = GetTime() - scan.start}
      setState(self, nil)
      self:Print("scan done in %.0fs: %d auctions, %d items, %d suffix variants", stats.seconds, auctions, nItems,
                 variants)
      if noLink > 0 then self:Debug("%d gear auctions without a link: no suffix price", noLink) end
      self:Fire("SCAN_DONE", scan.house, ts, stats)
    end)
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
  -- the replicate data goes away with the AH; while completing links, the scan ends with the links it has
  if self.scanState ~= "links" then self:AbortScan("auction house closed") end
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
