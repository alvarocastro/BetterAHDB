-- Item tooltips: vendor sell price and the lowest price from the last scan at your faction's auction house. Each of
-- these is an option (see Core.lua's settingSpecs): market value, the typical prices over the last 7 days once there
-- are a few days of history, how long ago it was scanned and how many were listed, the neutral auction house, the
-- Alt-click hint.
-- Random suffix gear: that suffix's price (plus, with market value, an "any suffix" line: min - market value of all
-- its suffixes); all its suffixes' price when that one wasn't seen.
-- Each line's label has the color chosen in the options; prices are white. Prices are per unit; holding Shift over a
-- stack (bags, bank) shows them for the whole stack ("Vendor x10", the "x10" in its own color; "x1" on a single item).
local _, ns = ...

local TYPICAL_DAYS = 7
local TYPICAL_MIN_DAYS = 3 -- days with prices before the 7 day line shows

-- Hex RRGGBB of a color setting (its value is one of ns.colorChoices); yellow when it's none of them.
local function hex(settingKey)
  local value = ns.db[settingKey]
  for _, c in ipairs(ns.colorChoices) do
    if c[1] == value then return c[3] end
  end
  return "ffd100"
end

-- Label color of a color setting: r, g, b.
local function color(settingKey)
  local h = hex(settingKey)
  return tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255
end

-- BetterVendorPrice installed: it shows the vendor prices, built on the game's own "Sell Price" line, so that line
-- stays and there's no Vendor line here.
local bvp = C_AddOns.IsAddOnLoaded("BetterVendorPrice")
ns:Listen("LOGIN", function() bvp = C_AddOns.IsAddOnLoaded("BetterVendorPrice") end)

local function showVendor() return ns.db and ns.db.vendor and not bvp end

-- Stack size of the hovered item: the game's "Sell Price" line is the whole stack's price, so it's that divided by
-- the unit price; else item buttons (bags, bank) keep it in .count. 1 when unknown.
local function stackCount(tt, data, unit)
  local native = ns:SellLinePrice(data)
  if native and unit and unit > 0 then return math.max(1, math.floor(native / unit + 0.5)) end
  local owner = tt.GetOwner and tt:GetOwner()
  local count = type(owner) == "table" and tonumber(owner.count)
  return count and count > 1 and count or 1
end

-- rgb: {r, g, b} of the label.
local function addLine(tt, rgb, label, value) tt:AddDoubleLine(label, value, rgb[1], rgb[2], rgb[3], 1, 1, 1) end

-- n: price multiplier (the stack size while Shift is down, else 1).
local function addPrice(tt, rgb, label, key, house, n)
  local p = ns:LastPrice(key, house)
  local ts, minU, market, qty = p[1], p[2], p[3], p[4]
  local db = ns.db
  addLine(tt, rgb, db.scanInfo and ("%s (%s ago, %d listed)"):format(label, ns:Age(ts), qty) or label,
          ns:Money(minU * n))
  if db.market and market ~= minU then addLine(tt, rgb, label .. " market value", ns:Money(market * n)) end
  if db.typical then
    local tmin, tmarket, days = ns:Typical(key, house, TYPICAL_DAYS)
    if days >= TYPICAL_MIN_DAYS then
      addLine(tt, rgb, ("%s %d days"):format(label, TYPICAL_DAYS), ns:Money(tmin * n) .. " - " .. ns:Money(tmarket * n))
    end
  end
end

local function onItemTooltip(tt, data)
  if not ns.db or not data or not data.id then return end
  local itemID = data.id
  local unit = ns:VendorPrice(itemID)
  local shift = IsShiftKeyDown()
  local n = shift and stackCount(tt, data, unit) or 1
  local tag = shift and (" |cff%sx%d|r"):format(hex("stackColor"), n) or "" -- |r: back to the label's color

  if showVendor() and unit and unit > 0 and ns:IsSellable(itemID) then
    addLine(tt, {color("vendorColor")}, "Vendor" .. tag, ns:Money(unit * n))
  end
  if not ns.db.tooltip then return end

  local link = data.guid and C_Item.GetItemLinkByGUID(data.guid) or data.hyperlink
  local suffix = ns:IsGear(itemID) and ns:SuffixKey(link)
  local own = ns:PlayerFaction()
  local factions = (own == "Neutral" or not ns.db.neutral) and {own} or {own, "Neutral"}
  for _, faction in ipairs(factions) do
    local house = ns:HouseKey(faction)
    local label = (faction == own and "Auction" or "Neutral auction") .. tag
    local rgb = {color(faction == own and "ahColor" or "neutralColor")}
    local any = ns:LastPrice(itemID, house)
    if suffix and ns:LastPrice(suffix, house) then
      addPrice(tt, rgb, label, suffix, house, n)
      if any and ns.db.market then
        addLine(tt, rgb, label .. " any suffix", ns:Money(any[2] * n) .. " - " .. ns:Money(any[3] * n))
      end
    elseif any then
      addPrice(tt, rgb, suffix and (label .. " any suffix") or label, itemID, house, n)
    end
  end
  if ns.db.historyHint and ns:LastPrice(itemID, ns:HouseKey(own)) then
    tt:AddLine("Alt-click: price history", 0.5, 0.5, 0.5)
  end
end

-- The game's own "Sell Price" line is left out while the Vendor line is on: it replaces it (a line pre-call that
-- returns true skips the line; the line stays in the tooltip data, for stackCount).
if TooltipDataProcessor.AddLinePreCall and Enum.TooltipDataLineType and Enum.TooltipDataLineType.SellPrice then
  TooltipDataProcessor.AddLinePreCall(Enum.TooltipDataLineType.SellPrice, function() return showVendor() or false end)
end

-- Registered for all tooltip types rather than for items: those calls run before each type's own, so these lines go
-- above the ones other addons add to item tooltips (they register for items).
if TooltipDataProcessor.AllTypes then
  TooltipDataProcessor.AddTooltipPostCall(TooltipDataProcessor.AllTypes, function(tt, data)
    if data and data.type == Enum.TooltipDataType.Item then onItemTooltip(tt, data) end
  end)
else
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onItemTooltip)
end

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
