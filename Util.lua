-- Small helpers shared by the modules.
local _, ns = ...

-- Copper with the gold/silver/copper icons, "?" for nil: "1 [g] 05 [s] 03 [c]", small coins, a space between each
-- number and its coin, silver and copper with two digits after a larger coin.
local COIN = "%s |TInterface\\MoneyFrame\\UI-%sIcon:12:12:0:0|t"

function ns:Money(copper)
  if not copper then return "?" end
  copper = math.floor(copper + 0.5)
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = COIN:format(g, "Gold") end
  if g > 0 or s > 0 then parts[#parts + 1] = COIN:format(g > 0 and ("%02d"):format(s) or s, "Silver") end
  parts[#parts + 1] = COIN:format((g > 0 or s > 0) and ("%02d"):format(c) or c, "Copper")
  return table.concat(parts, " ")
end

-- "5m", "3h", "2d" since a server timestamp.
function ns:Age(ts)
  local s = math.max(0, GetServerTime() - ts)
  if s < 3600 then return ("%dm"):format(math.floor(s / 60)) end
  if s < 86400 then return ("%dh"):format(math.floor(s / 3600)) end
  return ("%dd"):format(math.floor(s / 86400))
end

function ns:ItemIDFromLink(link) return link and tonumber(link:match("item:(%d+)")) end

-- Vendor sell price per unit; nil while the item info isn't loaded (see ns:LoadItems), 0 when vendors don't buy it.
function ns:VendorPrice(itemID) return (select(11, C_Item.GetItemInfo(itemID))) end

-- Price of the game's "Sell Price" line of some tooltip data (the whole stack under the mouse), nil if it has none.
function ns:SellLinePrice(data)
  for _, line in ipairs(data and data.lines or {}) do
    if line.type == Enum.TooltipDataLineType.SellPrice then return line.price end
  end
end

-- Whether vendors buy the item: some have a sell price in the item data but vendors refuse them (Instant Poison in
-- Forever), and the item's own tooltip has no "Sell Price" line. True while that tooltip isn't known yet (not cached).
local sellable = {} -- itemID -> boolean
function ns:IsSellable(itemID)
  if sellable[itemID] == nil then
    local data = C_TooltipInfo and C_TooltipInfo.GetItemByID(itemID)
    if not data or not data.lines or #data.lines == 0 then return true end
    sellable[itemID] = self:SellLinePrice(data) ~= nil
  end
  return sellable[itemID]
end

-- Loads the item info of a set of itemIDs, then calls done(left) once all loaded or after timeout seconds (left: how
-- many still aren't).
function ns:LoadItems(ids, done, timeout)
  local pending, n = {}, 0
  for id in pairs(ids) do
    if not C_Item.GetItemInfo(id) then
      pending[id] = true
      n = n + 1
      C_Item.RequestLoadItemDataByID(id)
    end
  end
  if n == 0 then return done(0) end
  local deadline = GetTime() + (timeout or 5)
  local function check()
    local left = 0
    for id in pairs(pending) do
      if C_Item.GetItemInfo(id) then
        pending[id] = nil
      else
        left = left + 1
      end
    end
    if left == 0 or GetTime() > deadline then return done(left) end
    C_Timer.After(0.25, check)
  end
  C_Timer.After(0.25, check)
end

-- 85231 -> "85,231".
function ns:Num(n)
  local s = tostring(math.floor(n or 0)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
  return (s:gsub("^,", ""))
end

-- Work per frame of the jobs spread over frames (reading a scan, its gear links, saving it, compacting the history).
ns.FRAME_BUDGET_MS = 12

-- The last space separated field of s (s itself if it has no space), for the history lists ("ts,min,median,qty ...").
-- Not s:match("(%S+)$"): Lua tries that from every position of the string, so its cost grows with the square of the
-- fields' length over a list of a few KB, and saving a scan looks up the last field of ~28K lists.
function ns.LastPoint(s)
  local at = s:match(".*() ")
  return at and s:sub(at + 1) or s
end

-- Market value: the quantity weighted median of the cheapest MARKET_SHARE of the units listed, so dear listings that
-- never sell don't pull it up. The same for everyone (it's saved and shared already computed).
ns.MARKET_SHARE = 0.25

local function byPrice(a, b) return a[1] < b[1] end

-- Min and market value of a list of {unitPrice, quantity}; 0, 0 for an empty list.
function ns:PriceStats(units)
  if #units == 0 then return 0, 0 end
  table.sort(units, byPrice)
  local total = 0
  for _, u in ipairs(units) do total = total + u[2] end
  local mid, seen = total * ns.MARKET_SHARE / 2, 0 -- the median of the cheapest share is that far into the list
  for _, u in ipairs(units) do
    seen = seen + u[2]
    if seen >= mid then return units[1][1], u[1] end
  end
  return units[1][1], units[#units][1]
end
