-- Random suffix gear ("of the Monkey", "of the Whale"...), the way AHDB handles it on WoW Forever.
-- A suffix there is one of the link's bonus IDs (one bonus ID per suffix, e.g. 12721 "of the Monkey"; the legacy
-- suffixID field of the link is unused). Each suffix variant gets its own prices under "itemID:bonusIDs"
-- (e.g. "6604:12721", see Database.lua's suffixes), while the itemID's prices have all its variants together.
local _, ns = ...

-- Bonus ID of the previews (recipes, quest rewards...) of items that have no suffix yet: not on actual items.
local PREVIEW_BONUS = "3524"
local LINK_GAP = 1 -- seconds between the starts of two passes over the missing links
local LINK_STALL = 5 -- seconds without a new link before giving up on the rest
local LINK_MAX = 120 -- seconds at most

-- "itemID:bonusIDs" key of the link's suffix variant, nil when it has none.
-- Link fields: id, enchant, 4 gems, suffixID, uniqueID, linkLevel, specID, upgradeType, itemContext, number of bonus
-- IDs, bonus IDs... The other fields that differ between otherwise identical copies (item context, the ContentTuning
-- modifier: where it dropped) are left out.
function ns:SuffixKey(link)
  local s = link and link:match("item:([^|]+)")
  if not s then return end
  local f = {}
  for v in (s .. ":"):gmatch("([^:]*):") do f[#f + 1] = v end
  local bonus = {}
  for i = 14, 13 + (tonumber(f[13]) or 0) do
    if f[i] and f[i] ~= "" and f[i] ~= PREVIEW_BONUS then bonus[#bonus + 1] = f[i] end
  end
  if #bonus == 0 then return end
  return f[1] .. ":" .. table.concat(bonus, ":")
end

-- Weapons and armor: the items that can have a random suffix. Cached, a scan asks ~85K times.
local gearCache = {}
function ns:IsGear(itemID)
  local g = gearCache[itemID]
  if g == nil then
    local classID = select(6, C_Item.GetItemInfoInstant(itemID))
    g = classID == Enum.ItemClass.Weapon or classID == Enum.ItemClass.Armor
    gearCache[itemID] = g
  end
  return g
end

-- gear = {n, idx[k] (replicate index), count[k], buyout[k], key[k]} (see Scan.lua); key[k] = the auction's suffix key
-- (SuffixKey), false when its link has no suffix, nil while it has no link yet.
-- Some auctions have no link yet when the scan is read: their item info is still loading (47K of 100K gear auctions at
-- the end of a 27s reading; REPLICATE_ITEM_LIST_UPDATE fires as it loads, not GET_ITEM_INFO_RECEIVED). Asks again in
-- passes, a pass at most once per LINK_GAP s and spread over frames (ns.FRAME_BUDGET_MS each: a pass over ~100K
-- auctions takes more than a frame), while the AH is open (the replicate data goes away with it), until none is
-- missing or no pass found a new one for LINK_STALL s, LINK_MAX s at most.
-- done(left): left = how many still have no link (their suffix is lost for this scan).
function ns:CompleteLinks(gear, done)
  local missing = {}
  for k = 1, gear.n do
    if gear.key[k] == nil then missing[#missing + 1] = k end
  end
  self:Debug("%d of %d gear auctions without a link yet", #missing, gear.n)
  self:Fire("SCAN_LINKS", 0, #missing, gear.n)
  local start = GetTime()
  local lastGain, passes = start, 0
  local pos, left, passStart

  local function finish(n)
    self:Debug("links after %d passes: %d still missing", passes, n)
    done(n)
  end

  local pass
  local function step()
    -- AH closed: still missing, the ones this pass found missing and the ones it hasn't checked yet
    if not self.ahOpen then return finish(#left + #missing - pos + 1) end
    local t0 = debugprofilestop()
    while pos <= #missing and debugprofilestop() - t0 < ns.FRAME_BUDGET_MS do
      local last = math.min(pos + 99, #missing)
      for j = pos, last do
        local k = missing[j]
        local link = C_AuctionHouse.GetReplicateItemLink(gear.idx[k])
        if link then gear.key[k] = self:SuffixKey(link) or false else left[#left + 1] = k end
      end
      pos = last + 1
    end
    if pos <= #missing then
      C_Timer.After(0, step)
      return
    end
    local gained = #missing - #left
    missing, left = left, nil
    passes = passes + 1
    local now = GetTime()
    if gained > 0 then lastGain = now end
    self:Fire("SCAN_LINKS", passes, #missing, gear.n)
    if #missing == 0 or now - lastGain >= LINK_STALL or now - start >= LINK_MAX then return finish(#missing) end
    C_Timer.After(math.max(0, LINK_GAP - (now - passStart)), pass)
  end

  function pass()
    pos, left, passStart = 1, {}, GetTime()
    step()
  end

  if #missing == 0 then return finish(0) end
  pass()
end

-- suffix key -> {qty, units} (same shape as Scan.lua's byItem), for the gear auctions that have a suffix.
function ns:GroupSuffixes(gear)
  local byKey = {}
  for k = 1, gear.n do
    local key = gear.key[k]
    if key then
      local t = byKey[key]
      if not t then
        t = {qty = 0, units = {}}
        byKey[key] = t
      end
      t.qty = t.qty + gear.count[k]
      if gear.buyout[k] > 0 then t.units[#t.units + 1] = {math.floor(gear.buyout[k] / gear.count[k]), gear.count[k]} end
    end
  end
  return byKey
end
