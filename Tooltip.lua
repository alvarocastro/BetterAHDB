-- Item tooltips: vendor sell price, and last scan price at the auction houses this character can use (its faction's
-- and the neutral one), with the typical price over the last 30 days once there are a few days of history.
-- Random suffix gear: that suffix's prices plus an "any suffix" line (min - median of all its suffixes); all its
-- suffixes' prices when that one wasn't seen.
-- Prices are per unit; holding Shift over a stack (bags, bank) shows them for the whole stack ("Vendor x10").
local _, ns = ...

local LR, LG, LB = 0.6, 0.9, 1 -- label color
local TYPICAL_DAYS = 30
local TYPICAL_MIN_DAYS = 3 -- days with prices before the 30 day line shows

-- Stack size of the hovered item: item buttons (bags, bank) keep it in .count. 1 when unknown.
local function stackCount(tt)
  local owner = tt.GetOwner and tt:GetOwner()
  local count = type(owner) == "table" and tonumber(owner.count)
  return count and count > 1 and count or 1
end

local function addLine(tt, label, value) tt:AddDoubleLine(label, value, LR, LG, LB, 1, 1, 1) end

-- n: price multiplier (the stack size while Shift is down, else 1).
local function addPrice(tt, label, key, house, n)
  local p = ns:LastPrice(key, house)
  local ts, minU, median, qty = p[1], p[2], p[3], p[4]
  addLine(tt, ("%s (%s ago, %d listed)"):format(label, ns:Age(ts), qty), ns:Money(minU * n))
  if median ~= minU then addLine(tt, label .. " median", ns:Money(median * n)) end
  local tmin, tmed, days = ns:Typical(key, house, TYPICAL_DAYS)
  if days >= TYPICAL_MIN_DAYS then
    addLine(tt, ("%s %d days"):format(label, TYPICAL_DAYS), ns:Money(tmin * n) .. " - " .. ns:Money(tmed * n))
  end
end

local function onItemTooltip(tt, data)
  if not ns.db or not data or not data.id then return end
  local itemID = data.id
  local n = IsShiftKeyDown() and stackCount(tt) or 1
  local tag = n > 1 and (" x%d"):format(n) or ""

  if ns.db.vendor then
    local unit = ns:VendorPrice(itemID)
    if unit and unit > 0 then addLine(tt, "Vendor" .. tag, ns:Money(unit * n)) end
  end
  if not ns.db.tooltip then return end

  local link = data.guid and C_Item.GetItemLinkByGUID(data.guid) or data.hyperlink
  local suffix = ns:IsGear(itemID) and ns:SuffixKey(link)
  local own = ns:PlayerFaction()
  local factions = own == "Neutral" and {own} or {own, "Neutral"}
  for _, faction in ipairs(factions) do
    local house = ns:HouseKey(faction)
    local label = (faction == own and "AH" or "Neutral AH") .. tag
    local any = ns:LastPrice(itemID, house)
    if suffix and ns:LastPrice(suffix, house) then
      addPrice(tt, label, suffix, house, n)
      if any then addLine(tt, label .. " any suffix", ns:Money(any[2] * n) .. " - " .. ns:Money(any[3] * n)) end
    elseif any then
      addPrice(tt, suffix and (label .. " any suffix") or label, itemID, house, n)
    end
  end
  if ns:LastPrice(itemID, ns:HouseKey(own)) then
    tt:AddLine("Alt-click: price history", 0.5, 0.5, 0.5)
  end
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onItemTooltip)

-- Redraw the open item tooltip when Shift goes down or up, so the stack prices show without moving the mouse.
ns:On("MODIFIER_STATE_CHANGED", function(_, key)
  if not (key == "LSHIFT" or key == "RSHIFT") or not GameTooltip:IsShown() then return end
  local owner = GameTooltip:GetOwner()
  if owner and owner.UpdateTooltip then
    owner:UpdateTooltip()
  elseif GameTooltip.RefreshData then
    GameTooltip:RefreshData()
  end
end)
