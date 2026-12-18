-- Random suffix gear ("of the Monkey", "of the Whale"...), the way AHDB handles it on WoW Forever.
-- A suffix there is one of the link's bonus IDs (one bonus ID per suffix, e.g. 12721 "of the Monkey"; the legacy
-- suffixID field of the link is unused). Each suffix variant gets its own prices under "itemID:bonusIDs"
-- (e.g. "6604:12721", see Database.lua's suffixes), while the itemID's prices have all its variants together.
local _, ns = ...

-- Bonus ID of the previews (recipes, quest rewards...) of items that have no suffix yet: not on actual items.
local PREVIEW_BONUS = "3524"
local LINK_TRIES = 10 -- one per second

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

-- gear = {n, idx[k] (replicate index), count[k], buyout[k], link[k]} (see Scan.lua).
-- Some auctions have no link yet when the scan is read (their item info is still loading, ~20% of them per AHDB, all
-- there a few seconds later): asks again once a second, up to LINK_TRIES times and while the AH is open (the replicate
-- data goes away with it). done(left): left = how many still have no link (their suffix is lost for this scan).
function ns:CompleteLinks(gear, done)
  local missing = {}
  for k = 1, gear.n do
    if not gear.link[k] then missing[#missing + 1] = k end
  end
  self:Debug("%d of %d gear auctions without a link yet", #missing, gear.n)
  self:Fire("SCAN_LINKS", 0, LINK_TRIES, #missing, gear.n)
  local tries = 0
  local function try()
    if self.ahOpen then
      local left = {}
      for _, k in ipairs(missing) do
        local link = C_AuctionHouse.GetReplicateItemLink(gear.idx[k])
        if link then
          gear.link[k] = link
        else
          left[#left + 1] = k
        end
      end
      missing = left
    end
    tries = tries + 1
    self:Fire("SCAN_LINKS", tries, LINK_TRIES, #missing, gear.n)
    if #missing > 0 and tries < LINK_TRIES and self.ahOpen then
      C_Timer.After(1, try)
      return
    end
    self:Debug("links after %d tries: %d still missing", tries, #missing)
    done(#missing)
  end
  try()
end

-- suffix key -> {qty, units} (same shape as Scan.lua's byItem), for the gear auctions that have a suffix.
function ns:GroupSuffixes(gear)
  local byKey = {}
  for k = 1, gear.n do
    local key = self:SuffixKey(gear.link[k])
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
