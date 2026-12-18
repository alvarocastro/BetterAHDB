-- Small helpers shared by the modules.
local _, ns = ...

-- Copper with the gold/silver/copper icons; "?" for nil.
function ns:Money(copper)
  if not copper then return "?" end
  return C_CurrencyInfo.GetCoinTextureString(math.floor(copper + 0.5))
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

-- Min and quantity weighted median of a list of {unitPrice, quantity}; 0, 0 for an empty list.
function ns:PriceStats(units)
  if #units == 0 then return 0, 0 end
  table.sort(units, function(a, b) return a[1] < b[1] end)
  local total = 0
  for _, u in ipairs(units) do total = total + u[2] end
  local half, seen = total / 2, 0
  for _, u in ipairs(units) do
    seen = seen + u[2]
    if seen >= half then return units[1][1], u[1] end
  end
  return units[1][1], units[#units][1]
end
