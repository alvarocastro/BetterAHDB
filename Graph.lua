-- Price history window (Alt-click any item, or /bahdb price <item>): one bar per scan (recent) or per day (30 / 180
-- days) from the lowest unit price to the market value (see ns.PriceStats), the quantity listed in a strip below, the
-- vendor price as a green line. Hover a bar for its values. Movable, resizable (bottom right corner), Escape closes it.
local _, ns = ...

local FW, FH = 640, 400 -- default and smallest window size
local TOP = 104 -- window top to the plot
local QH = 30 -- quantity strip height
local NOT_PLOT = TOP + 4 + QH + 18 + 46 -- window height that isn't the plot: top, strip, time labels, stats line
local RIGHT = 24 -- space right of the plot
local MAX_BAR = 14 -- widest bar of a recent scan
local FACTIONS = {"Alliance", "Horde", "Neutral"}
local RANGES = { -- {button, days (nil: each recent scan), said as}
  {"Recent", nil, "recent scans"},
  {"30 days", 30, "last 30 days"},
  {"180 days", ns.DAILY_DAYS, "last 180 days"},
}
local BAR = {0.35, 0.65, 1, 0.75}
local MEDIAN = {1, 1, 1, 0.9}
local QTY = {0.7, 0.7, 0.7, 0.6}
local VENDOR = {0.2, 1, 0.2, 0.8}

local frame
local draw

-- sv.graph = {range, anySuffix, pos = {point, relativePoint, x, y}, size = {w, h}}
local function state()
  ns.sv.graph = ns.sv.graph or {range = 1}
  return ns.sv.graph
end

-- Texture pools: the i-th texture of a pool, created on first use, shown. hidePools hides them all before a redraw.
local pools = {}
local function tex(pool, parent, i, layer, color)
  pools[pool] = pools[pool] or {}
  local t = pools[pool][i]
  if not t then
    t = parent:CreateTexture(nil, layer)
    t:SetColorTexture(color[1], color[2], color[3], color[4])
    pools[pool][i] = t
  end
  t:Show()
  return t
end

local function hidePools()
  for _, pool in pairs(pools) do for _, t in ipairs(pool) do t:Hide() end end
end

-- Font strings under the quantity strip (time labels), same idea.
local function xlabel(i, x, text)
  local l = frame.xlabels[i]
  if not l then
    l = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.xlabels[i] = l
  end
  l:SetText(text)
  l:ClearAllPoints()
  l:SetPoint("TOPLEFT", frame.qty, "BOTTOMLEFT", x, -3)
  l:Show()
  return l
end

local function button(parent, text, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetText(text)
  b:SetSize(math.max(60, b:GetTextWidth() + 24), 20)
  b:SetScript("OnClick", onClick)
  return b
end

local function setHighlighted(b, on)
  if on then
    b:LockHighlight()
  else
    b:UnlockHighlight()
  end
end

-- Hover ---------------------------------------------------------------------------------------------------------------

-- Mouse over the plot or the strip (same x): highlight and tooltip of the nearest bar.
local function hover(f)
  local pts = frame.points
  if not pts or #pts == 0 then return end
  local x = GetCursorPosition() / f:GetEffectiveScale() - f:GetLeft()
  local best, bestD
  for i, p in ipairs(pts) do
    if p.x then
      local d = math.abs(p.x + p.w / 2 - x)
      if not bestD or d < bestD then best, bestD = i, d end
    end
  end
  if best and bestD > math.max(pts[best].w, 6) then best = nil end
  if best == frame.hovered then return end
  frame.hovered = best
  if not best then
    frame.highlight:Hide()
    GameTooltip:Hide()
    return
  end
  local p = pts[best]
  frame.highlight:ClearAllPoints()
  frame.highlight:SetPoint("BOTTOMLEFT", frame.plot, "BOTTOMLEFT", p.x, -QH - 4)
  frame.highlight:SetSize(p.w, frame.plot:GetHeight() + QH + 4)
  frame.highlight:Show()
  local daily = RANGES[frame.range][2] ~= nil
  GameTooltip:SetOwner(f, "ANCHOR_CURSOR")
  GameTooltip:SetText(date(daily and "%a %b %d" or "%a %b %d %H:%M", p[1]))
  if p[3] > 0 then
    GameTooltip:AddDoubleLine("Min", ns:Money(p[2]), 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine("Market value", ns:Money(p[3]), 1, 1, 1, 1, 1, 1)
  else
    GameTooltip:AddLine("Only bids (no buyout)", 0.7, 0.7, 0.7)
  end
  GameTooltip:AddDoubleLine(daily and "Listed (average)" or "Listed", ns:Num(p[4]), 1, 1, 1, 1, 1, 1)
  if daily then GameTooltip:AddDoubleLine("Scans that day", p[5], 1, 1, 1, 1, 1, 1) end
  GameTooltip:Show()
end

local function stopHover()
  frame.hovered = nil
  frame.highlight:Hide()
  GameTooltip:Hide()
end

-- Window --------------------------------------------------------------------------------------------------------------

local function savePlace(f)
  local p, _, rp, x, y = f:GetPoint()
  state().pos = {p, rp, x, y}
end

local function build()
  frame = CreateFrame("Frame", "BetterAHDBGraph", UIParent, "BackdropTemplate")
  local maxW, maxH = UIParent:GetWidth(), UIParent:GetHeight()
  local size = state().size or {FW, FH}
  frame:SetSize(math.max(FW, math.min(maxW, size[1])), math.max(FH, math.min(maxH, size[2])))
  local pos = state().pos
  if pos then
    frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  else
    frame:SetPoint("CENTER")
  end
  frame:SetFrameStrata("DIALOG")
  frame:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = {left = 11, right = 11, top = 11, bottom = 11},
  })
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:SetResizable(true)
  frame:SetResizeBounds(FW, FH, maxW, maxH)
  frame:SetClampedToScreen(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(f)
    f:StopMovingOrSizing()
    savePlace(f)
  end)
  table.insert(UISpecialFrames, "BetterAHDBGraph") -- Escape closes it

  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -7, 7)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
  grip:SetScript("OnMouseUp", function()
    frame:StopMovingOrSizing()
    savePlace(frame)
    state().size = {frame:GetSize()}
  end)

  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -6, -6)

  -- item icon (hover: the item's tooltip), name, and a line with the vendor price and the last AH price
  local icon = CreateFrame("Button", nil, frame)
  icon:SetSize(36, 36)
  icon:SetPoint("TOPLEFT", 22, -22)
  frame.icon = icon:CreateTexture(nil, "ARTWORK")
  frame.icon:SetAllPoints()
  icon:SetScript("OnEnter", function(b)
    GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    if frame.link then
      GameTooltip:SetHyperlink(frame.link)
    else
      GameTooltip:SetItemByID(frame.itemID)
    end
    GameTooltip:Show()
  end)
  icon:SetScript("OnLeave", GameTooltip_Hide)
  frame.name = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  frame.name:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, -1)
  frame.info = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.info:SetPoint("BOTTOMLEFT", icon, "BOTTOMRIGHT", 10, 2)

  -- random suffix gear: that suffix's prices (default) or all the item's suffixes together
  local exact = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
  exact:SetSize(24, 24)
  exact:SetPoint("TOPRIGHT", -40, -20)
  exact.Text:ClearAllPoints()
  exact.Text:SetPoint("RIGHT", exact, "LEFT", 0, 0)
  exact.Text:SetText("This suffix only")
  exact:SetScript("OnClick", function(b)
    state().anySuffix = not b:GetChecked()
    draw()
  end)
  exact:SetScript("OnEnter", function(b)
    GameTooltip:SetOwner(b, "ANCHOR_TOP")
    GameTooltip:SetText("Random suffix")
    GameTooltip:AddLine("Checked: prices of this suffix only. Unchecked: all the suffixes of the item together.", 1, 1,
                        1, true)
    GameTooltip:Show()
  end)
  exact:SetScript("OnLeave", GameTooltip_Hide)
  frame.exact = exact

  -- auction house buttons on the left, range buttons on the right
  frame.factionButtons = {}
  local x = 20
  for i, faction in ipairs(FACTIONS) do
    local b = button(frame, faction, function()
      frame.faction = faction
      draw()
    end)
    b:SetPoint("TOPLEFT", x, -72)
    x = x + b:GetWidth() + 2
    frame.factionButtons[i] = b
  end
  frame.rangeButtons = {}
  x = 20
  for i = #RANGES, 1, -1 do
    local b = button(frame, RANGES[i][1], function()
      frame.range = i
      state().range = i
      draw()
    end)
    b:SetPoint("TOPRIGHT", -x, -72)
    x = x + b:GetWidth() + 2
    frame.rangeButtons[i] = b
  end

  local plot = CreateFrame("Frame", nil, frame)
  local bg = plot:CreateTexture(nil, "BACKGROUND")
  bg:SetColorTexture(0, 0, 0, 0.35)
  bg:SetAllPoints()
  frame.plot = plot

  local qty = CreateFrame("Frame", nil, frame)
  qty:SetHeight(QH)
  qty:SetPoint("TOPLEFT", plot, "BOTTOMLEFT", 0, -4)
  qty:SetPoint("TOPRIGHT", plot, "BOTTOMRIGHT", 0, -4)
  local qbg = qty:CreateTexture(nil, "BACKGROUND")
  qbg:SetColorTexture(0, 0, 0, 0.35)
  qbg:SetAllPoints()
  frame.qty = qty
  local qlabel = qty:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  qlabel:SetPoint("RIGHT", qty, "LEFT", -4, 0)
  qlabel:SetText("listed")
  frame.qmax = qty:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  frame.qmax:SetPoint("TOPLEFT", 2, -2)

  for _, f in ipairs({plot, qty}) do
    f:EnableMouse(true)
    f:SetScript("OnEnter", function() f:SetScript("OnUpdate", hover) end)
    f:SetScript("OnLeave", function()
      f:SetScript("OnUpdate", nil)
      stopHover()
    end)
  end
  frame.highlight = plot:CreateTexture(nil, "OVERLAY")
  frame.highlight:SetColorTexture(1, 1, 1, 0.15)

  frame.ylabels = {}
  for i = 1, 3 do
    frame.ylabels[i] = plot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.ylabels[i]:SetJustifyH("RIGHT")
  end
  frame.vendorLabel = plot:CreateFontString(nil, "OVERLAY", "GameFontGreenSmall")
  frame.vendorLabel:SetText("vendor")
  frame.empty = plot:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  frame.empty:SetPoint("CENTER")
  frame.xlabels = {}

  frame.stats = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  frame.stats:SetPoint("BOTTOMLEFT", 22, 22)

  -- redrawn at the new size, at most once per frame while resizing
  local pending
  frame:SetScript("OnSizeChanged", function()
    if pending then return end
    pending = true
    C_Timer.After(0, function()
      pending = false
      if frame:IsShown() and frame.itemID then draw() end
    end)
  end)
  frame:SetScript("OnHide", stopHover)
end

-- Drawing -------------------------------------------------------------------------------------------------------------

-- Price of a grid line, rounded to what's worth reading: whole gold from 100g, whole silver from 1g.
local function roundPrice(v)
  local unit = v >= 1000000 and 10000 or v >= 10000 and 100 or 1
  return math.floor(v / unit + 0.5) * unit
end

-- The plot fills the window after the price labels on its left. Returns its width and height.
local function layout(labelWidth)
  local left = math.max(60, labelWidth + 30)
  local w, h = frame:GetWidth() - left - RIGHT, frame:GetHeight() - NOT_PLOT
  frame.plot:ClearAllPoints()
  frame.plot:SetPoint("TOPLEFT", left, -TOP)
  frame.plot:SetSize(w, h)
  return w, h
end

-- Recent scans: one slot each, side by side; a line and the date where a new day starts.
local function placeRecent(pts, W, H)
  local slot = W / #pts
  local bw = math.max(2, math.min(slot - 1, MAX_BAR))
  local nl, nd, labelEnd = 0, 0, -math.huge
  for i, p in ipairs(pts) do
    local x = (i - 1) * slot
    local newDay = i == 1 or date("%x", p[1]) ~= date("%x", pts[i - 1][1])
    if newDay then
      if i > 1 then
        nd = nd + 1
        local line = tex("day", frame.plot, nd, "BORDER", {1, 1, 1, 0.25})
        line:SetPoint("BOTTOMLEFT", frame.plot, "BOTTOMLEFT", x, -QH - 4)
        line:SetSize(1, H + QH + 4)
      end
      local text = date("%a %b %d", p[1])
      local l = xlabel(nl + 1, 0, text)
      local lw = l:GetStringWidth()
      local lx = math.max(0, math.min(x + 2, W - lw))
      if lx >= labelEnd + 8 then
        nl = nl + 1
        xlabel(nl, lx, text)
        labelEnd = lx + lw
      else
        l:Hide()
      end
    end
    p.x, p.w = x + (slot - bw) / 2, bw
  end
end

-- Daily points: x by day over the range, the first and last dates under the strip.
local function placeDaily(pts, W, days, first)
  local w = W / days
  for _, p in ipairs(pts) do p.x, p.w = p.d * w, math.max(2, w - 1) end
  xlabel(1, 0, date("%b %d", first * ns.DAY))
  local l = xlabel(2, 0, "today")
  l:ClearAllPoints()
  l:SetPoint("TOPRIGHT", frame.qty, "BOTTOMRIGHT", 0, -3)
end

draw = function()
  local self = ns
  local id, faction, range = frame.itemID, frame.faction, frame.range
  local house = self:HouseKey(faction)
  hidePools()
  stopHover()
  for _, l in ipairs(frame.xlabels) do l:Hide() end
  for _, l in ipairs(frame.ylabels) do l:Hide() end
  frame.vendorLabel:Hide()
  frame.qmax:SetText("")

  -- history key: that suffix's or the itemID's (all suffixes)
  local exact = frame.suffix ~= nil and not state().anySuffix
  local key = exact and frame.suffix or id
  frame.exact:SetShown(frame.suffix ~= nil)
  frame.exact:SetChecked(exact)

  local _, link, _, _, _, _, _, _, _, icon = C_Item.GetItemInfo(id)
  frame.icon:SetTexture(icon or C_Item.GetItemIconByID(id))
  if exact then
    frame.name:SetText(frame.link)
  else
    frame.name:SetText((link or ("item " .. id)) .. (frame.suffix and " |cFFA0A0A0(any suffix)|r" or ""))
  end
  local vp = self:IsSellable(id) and self:VendorPrice(id)
  if vp == 0 then vp = nil end
  local info = vp and ("Vendor " .. self:Money(vp)) or "No vendor price"
  local last = self:LastPrice(key, house)
  if last then
    info = ("%s    %s AH %s ago: min %s, market value %s, %s listed"):format(info, faction, self:Age(last[1]),
                                                                       self:Money(last[2]), self:Money(last[3]),
                                                                       self:Num(last[4]))
  end
  frame.info:SetText(info)

  for i, f in ipairs(FACTIONS) do
    local b = frame.factionButtons[i]
    b:SetEnabled(self:LastPrice(key, self:HouseKey(f)) ~= nil)
    setHighlighted(b, f == faction)
  end
  for i, b in ipairs(frame.rangeButtons) do setHighlighted(b, i == range) end

  -- the range's points
  local days = RANGES[range][2]
  local now = GetServerTime()
  local first = days and math.floor(now / ns.DAY) - days + 1
  local pts = {}
  if days then
    for _, p in ipairs(self:DailyHistory(key, house)) do
      p.d = math.floor(p[1] / ns.DAY) - first
      if p.d >= 0 then pts[#pts + 1] = p end
    end
  else
    pts = self:RecentHistory(key, house)
  end
  frame.points = pts

  -- price scale: lowest min to the highest market value (its 95th percentile when there are many, so one silly listing
  -- doesn't flatten everything), the vendor price too when it's close
  local lo, meds = nil, {}
  for _, p in ipairs(pts) do
    if p[2] > 0 and (not lo or p[2] < lo) then lo = p[2] end
    if p[3] > 0 then meds[#meds + 1] = p[3] end
  end
  table.sort(meds)
  local hi = #meds >= 20 and meds[math.ceil(#meds * 0.95)] or meds[#meds] or lo
  lo = lo or hi
  if not lo then
    layout(0)
    frame.empty:SetText(("%s at the %s AH in the %s"):format(
                          #pts > 0 and "Only bids (no buyout)" or (exact and "This suffix not seen" or "Not seen"),
                          faction, RANGES[range][3]))
    frame.empty:Show()
    frame.stats:SetText("")
    return
  end
  frame.empty:Hide()
  if vp and vp > lo / 3 and vp < hi * 3 then lo, hi = math.min(lo, vp), math.max(hi, vp) end
  local pad = (hi - lo) * 0.08
  if pad == 0 then pad = hi * 0.1 + 1 end
  lo, hi = math.max(0, lo - pad), hi + pad

  -- price labels first: the plot starts after the widest one
  local H = frame:GetHeight() - NOT_PLOT
  local function y(v) return math.max(0, math.min(1, (v - lo) / (hi - lo))) * H end
  local grid, labelWidth = {}, 0
  for i = 1, 3 do
    grid[i] = roundPrice(lo + (hi - lo) * (i - 1) / 2)
    local l = frame.ylabels[i]
    l:SetText(self:Money(grid[i]))
    l:ClearAllPoints()
    l:SetPoint("RIGHT", frame.plot, "BOTTOMLEFT", -4, y(grid[i]))
    l:Show()
    labelWidth = math.max(labelWidth, l:GetStringWidth())
  end
  local W = layout(labelWidth)
  for i, v in ipairs(grid) do
    local g = tex("grid", frame.plot, i, "BORDER", {1, 1, 1, 0.08})
    g:SetPoint("BOTTOMLEFT", frame.plot, "BOTTOMLEFT", 0, y(v))
    g:SetSize(W, 1)
  end
  if days then
    placeDaily(pts, W, days, first)
  else
    placeRecent(pts, W, H)
  end
  if vp and vp >= lo and vp <= hi then
    local v = tex("vendor", frame.plot, 1, "ARTWORK", VENDOR)
    v:SetPoint("BOTTOMLEFT", frame.plot, "BOTTOMLEFT", 0, y(vp))
    v:SetSize(W, 1)
    frame.vendorLabel:ClearAllPoints()
    frame.vendorLabel:SetPoint("BOTTOMRIGHT", frame.plot, "BOTTOMRIGHT", -2, y(vp) + 1)
    frame.vendorLabel:Show()
  end

  local maxQ = 0
  for _, p in ipairs(pts) do maxQ = math.max(maxQ, p[4]) end
  frame.qmax:SetText("max " .. self:Num(maxQ))
  for i, p in ipairs(pts) do
    if p[2] > 0 or p[3] > 0 then
      local bottom = y(p[2] > 0 and p[2] or p[3])
      local top = y(p[3] > 0 and p[3] or p[2])
      local b = tex("bar", frame.plot, i, "ARTWORK", BAR)
      b:SetPoint("BOTTOMLEFT", frame.plot, "BOTTOMLEFT", p.x, bottom)
      b:SetSize(p.w, math.max(2, top - bottom))
      local t = tex("median", frame.plot, i, "OVERLAY", MEDIAN)
      t:SetPoint("BOTTOMLEFT", frame.plot, "BOTTOMLEFT", p.x - 1, math.min(top, H - 2))
      t:SetSize(p.w + 2, 2)
    end
    if maxQ > 0 and p[4] > 0 then
      local q = tex("qty", frame.qty, i, "ARTWORK", QTY)
      q:SetPoint("BOTTOMLEFT", frame.qty, "BOTTOMLEFT", p.x, 0)
      q:SetSize(p.w, math.max(1, p[4] / maxQ * (QH - 2)))
    end
  end

  -- typical price over the last week / month (median of the daily market values), lowest min in the range shown
  local _, med7 = self:Typical(key, house, 7)
  local _, med30 = self:Typical(key, house, 30)
  local low
  for _, p in ipairs(pts) do if p[2] > 0 and (not low or p[2] < low[2]) then low = p end end
  local parts = {("7 day market value %s"):format(self:Money(med7)),
                 ("30 day market value %s"):format(self:Money(med30))}
  if low then parts[#parts + 1] = ("lowest %s (%s ago)"):format(self:Money(low[2]), self:Age(low[1])) end
  frame.stats:SetText(table.concat(parts, "    "))
end

-- Opening -------------------------------------------------------------------------------------------------------------

-- Opens (or switches) the window to that item; with its link: that suffix (random suffix gear).
function ns:ShowGraph(itemID, link)
  if not frame then build() end
  frame.itemID = itemID
  frame.suffix = self:IsGear(itemID) and self:SuffixKey(link) or nil
  frame.link = frame.suffix and link
  frame.range = frame.range or state().range or 1
  -- the open AH, else this character's faction's, else the first with prices
  local faction = self.ahFaction or self:PlayerFaction()
  if not self:LastPrice(itemID, self:HouseKey(faction)) then
    for _, f in ipairs(FACTIONS) do
      if self:LastPrice(itemID, self:HouseKey(f)) then
        faction = f
        break
      end
    end
  end
  frame.faction = faction
  frame:Show()
  draw()
  -- name, icon and vendor price once the item info is loaded
  self:LoadItems({[itemID] = true}, function()
    if frame.itemID == itemID and frame:IsShown() then draw() end
  end)
end

local function redraw()
  if frame and frame:IsShown() and frame.itemID then draw() end
end
ns:Listen("SCAN_DONE", redraw)
ns:Listen("HISTORY_CHANGED", redraw)

-- Alt-click any item: bags, bank, chat links, merchant, character... all go through HandleModifiedItemClick.
ns:Listen("LOGIN", function(self)
  hooksecurefunc("HandleModifiedItemClick", function(link)
    local id = IsAltKeyDown() and self:ItemIDFromLink(link)
    if id then self:ShowGraph(id, link) end
  end)
end)

-- The AH lists don't: hooked on their own (browse results, the item at the top of the buy pages).
local ahHooked = false
ns:Listen("AH_SHOW", function(self)
  if ahHooked or not AuctionHouseFrame then return end
  ahHooked = true
  local browse = AuctionHouseFrame.BrowseResultsFrame
  if browse and browse.OnBrowseResultSelected then
    hooksecurefunc(browse, "OnBrowseResultSelected", function(_, result)
      if IsAltKeyDown() and result and result.itemKey then self:ShowGraph(result.itemKey.itemID) end
    end)
  end
  local commodities = AuctionHouseFrame.CommoditiesBuyFrame
  local items = AuctionHouseFrame.ItemBuyFrame
  for _, display in ipairs({
    commodities and commodities.BuyDisplay and commodities.BuyDisplay.ItemDisplay,
    items and items.ItemDisplay,
  }) do
    if display and display.GetItemKey then
      display:HookScript("OnClick", function(d)
        local itemKey = IsAltKeyDown() and d:GetItemKey()
        if itemKey then self:ShowGraph(itemKey.itemID) end
      end)
    end
  end
end)

-- /bahdb price <item> -------------------------------------------------------------------------------------------------

local MIN_SEARCH = 3 -- characters for a search by part of the name
local MAX_LISTED = 10

-- Item named by a link, an itemID or a name. done(itemID, link) for an exact match, else done(nil, nil, matches):
-- {id, name, link} of the items of the price history whose name contains the text, closest (shortest) names first.
function ns:FindItem(text, done)
  local link = text:find("|Hitem:", 1, true) and text or nil
  local id = self:ItemIDFromLink(text) or tonumber(text:match("^%s*(%d+)%s*$")) or
               self:ItemIDFromLink(select(2, C_Item.GetItemInfo(text)))
  if id then return done(id, link) end
  local name = text:lower()
  local ids = {}
  for _, h in pairs(self.sv.houses) do
    for _, t in ipairs({h.recent, h.daily}) do
      for key in pairs(t) do if type(key) == "number" then ids[key] = true end end
    end
  end
  self:LoadItems(ids, function()
    local matches = {}
    for item in pairs(ids) do
      local n, l = C_Item.GetItemInfo(item)
      if n then
        local lower = n:lower()
        if lower == name then return done(item) end
        if #name >= MIN_SEARCH and lower:find(name, 1, true) then
          matches[#matches + 1] = {id = item, name = n, link = l}
        end
      end
    end
    table.sort(matches, function(a, b)
      if #a.name ~= #b.name then return #a.name < #b.name end
      return a.name < b.name
    end)
    done(nil, nil, matches)
  end, 3)
end

ns:AddCommand("price", function(self, rest)
  if rest == "" then
    self:Print("usage: /bahdb price <item name, itemID or shift-click an item> (or Alt-click any item)")
    return
  end
  self:FindItem(rest, function(id, link, matches)
    if not id and #matches == 1 then id = matches[1].id end
    if id then return self:ShowGraph(id, link) end
    if #matches == 0 then
      self:Print("no item named \"%s\" in the price history%s", rest,
                 #rest < MIN_SEARCH and (" (%d characters or more for part of a name)"):format(MIN_SEARCH) or "")
      return
    end
    local links = {}
    for i = 1, math.min(#matches, MAX_LISTED) do links[i] = matches[i].link or matches[i].name end
    local more = #matches > MAX_LISTED and (" (+%d more)"):format(#matches - MAX_LISTED) or ""
    self:Print("%d items match \"%s\", Alt-click one: %s%s", #matches, rest, table.concat(links, ", "), more)
  end)
end, "price <name|itemID|link> - price history graph (also Alt-click any item)")
