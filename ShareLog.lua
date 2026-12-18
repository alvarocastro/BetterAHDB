-- Price sharing log (/bahdb share debug): a window with every message sent and received (Sync.lua), decoded.
-- Movable, resizable from the corner, Escape closes it; its place and size are saved. It logs from the first time
-- it opens until the end of the session, also while closed.
--   10:42:04 Dolape Aestethic online
--   10:42:05 received from Dolape Aestethic, Alliance: 7 prices (5 new), 69 bytes
--     14/12 14:20 (33m ago): + [Linen Cloth] 9c / 12c x640, = [Silk Cloth] 1s 18c / 1s 50c x980, ...
-- Items are links: hover for the tooltip, Alt-click for the price history.
local _, ns = ...

local W, H = 560, 320 -- default size
local MIN_W, MIN_H = 360, 180
local MAX_LINES = 1000

local GREY, GREEN, RED, BLUE = "|cFF808080", "|cFF40FF40", "|cFFFF4040", "|cFF99E5FF"
local MARK = {new = GREEN .. "+|r ", old = GREY .. "=|r ", invalid = RED .. "!|r "}

local frame

-- sv.shareLog = {pos = {point, relativePoint, x, y}, size = {w, h}}
local function state()
  ns.sv.shareLog = ns.sv.shareLog or {}
  return ns.sv.shareLog
end

-- Formatting ----------------------------------------------------------------------------------------------------------

-- "4g 85s 3c": no coin icons, a message lists ~30 prices.
local function money(c)
  if c == 0 then return "no buyout" end
  local parts = {}
  local g, s, cc = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  if g > 0 then parts[#parts + 1] = g .. "g" end
  if s > 0 then parts[#parts + 1] = s .. "s" end
  if cc > 0 then parts[#parts + 1] = cc .. "c" end
  return table.concat(parts, " ")
end

-- The key's item link (a suffix variant's own, with its bonus IDs, when the client gives it), else "item 2589" while
-- the item's info loads.
local function itemText(key)
  local id = tonumber(tostring(key):match("^(%d+)"))
  local bonus = type(key) == "string" and key:match(":(.*)")
  if bonus then
    local n = select(2, bonus:gsub(":", "")) + 1
    -- item:id + 11 empty fields (enchant ... item context), number of bonus IDs, bonus IDs (see Suffix.lua)
    local _, link = C_Item.GetItemInfo(("item:%d%s:%d:%s"):format(id, (":"):rep(11), n, bonus))
    if link then return link end
  end
  local _, link = C_Item.GetItemInfo(id)
  if not link then C_Item.RequestLoadItemDataByID(id) end
  return (link or ("item " .. id)) .. (bonus and (" [" .. bonus .. "]") or "")
end

local function add(text)
  if frame then frame.log:AddMessage(text) end
end

local function updateStatus()
  if frame and frame:IsShown() then frame.status:SetText(ns:ShareStatus()) end
end

-- entries: {key, {ts, min, median, qty}, status}. One line per scan time.
local function addEntries(entries)
  local groups, order = {}, {}
  for _, e in ipairs(entries) do
    local p, ts = e[2], e[2][1]
    if not groups[ts] then
      groups[ts] = {}
      order[#order + 1] = ts
    end
    local price = (p[3] ~= p[2] and (money(p[2]) .. " / " .. money(p[3])) or money(p[2])) .. " x" .. p[4]
    if e[3] == "old" then price = GREY .. price .. "|r" end
    if e[3] == "invalid" then price = RED .. price .. "|r" end
    groups[ts][#groups[ts] + 1] = (MARK[e[3]] or "") .. itemText(e[1]) .. " " .. price
  end
  table.sort(order)
  for _, ts in ipairs(order) do
    add(("    %s%s (%s ago):|r %s"):format(GREY, date("%d/%m %H:%M", ts), ns:Age(ts), table.concat(groups[ts], ", ")))
  end
end

local function now() return GREY .. date("%H:%M:%S") .. "|r " end

-- Window --------------------------------------------------------------------------------------------------------------

local function savePlace(f)
  local p, _, rp, x, y = f:GetPoint()
  state().pos = {p, rp, x, y}
end

local function build()
  frame = CreateFrame("Frame", "BetterAHDBShareLog", UIParent, "BackdropTemplate")
  local maxW, maxH = UIParent:GetWidth(), UIParent:GetHeight()
  local size = state().size or {W, H}
  frame:SetSize(math.max(MIN_W, math.min(maxW, size[1])), math.max(MIN_H, math.min(maxH, size[2])))
  local pos = state().pos
  if pos then
    frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  else
    frame:SetPoint("CENTER")
  end
  frame:SetFrameStrata("MEDIUM")
  frame:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = {left = 11, right = 11, top = 11, bottom = 11},
  })
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:SetResizable(true)
  frame:SetResizeBounds(MIN_W, MIN_H, maxW, maxH)
  frame:SetClampedToScreen(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(f)
    f:StopMovingOrSizing()
    savePlace(f)
  end)
  frame:SetScript("OnShow", updateStatus)
  table.insert(UISpecialFrames, "BetterAHDBShareLog") -- Escape closes it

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

  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 20, -18)
  title:SetText("BetterAHDB price sharing")

  frame.status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  frame.status:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
  frame.status:SetPoint("RIGHT", -36, 0)
  frame.status:SetJustifyH("LEFT")

  local log = CreateFrame("ScrollingMessageFrame", nil, frame)
  log:SetPoint("TOPLEFT", frame.status, "BOTTOMLEFT", 0, -8)
  log:SetPoint("BOTTOMRIGHT", -22, 42)
  log:SetFontObject(GameFontHighlightSmall)
  log:SetJustifyH("LEFT")
  log:SetFading(false)
  log:SetMaxLines(MAX_LINES)
  log:SetHyperlinksEnabled(true)
  log:EnableMouseWheel(true)
  -- wheel: 3 lines; Shift: to the top / bottom
  log:SetScript("OnMouseWheel", function(f, delta)
    if IsShiftKeyDown() then
      if delta > 0 then f:ScrollToTop() else f:ScrollToBottom() end
    else
      for _ = 1, 3 do if delta > 0 then f:ScrollUp() else f:ScrollDown() end end
    end
  end)
  log:SetScript("OnHyperlinkEnter", function(f, link)
    GameTooltip:SetOwner(f, "ANCHOR_CURSOR")
    GameTooltip:SetHyperlink(link)
    GameTooltip:Show()
  end)
  log:SetScript("OnHyperlinkLeave", GameTooltip_Hide)
  -- Alt-click: price history (Graph.lua hooks HandleModifiedItemClick, which SetItemRef calls)
  log:SetScript("OnHyperlinkClick", function(_, link, text, button) SetItemRef(link, text, button) end)
  frame.log = log

  local clear = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  clear:SetText("Clear")
  clear:SetSize(70, 20)
  clear:SetPoint("BOTTOMLEFT", 18, 16)
  clear:SetScript("OnClick", function() log:Clear() end)

  local legend = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  legend:SetPoint("LEFT", clear, "RIGHT", 10, 0)
  legend:SetPoint("RIGHT", -28, 0)
  legend:SetJustifyH("LEFT")
  legend:SetText(MARK.new .. "added to your history   " .. MARK.old .. "already had a price that close   " ..
                   MARK.invalid .. "invalid   |cFFA0A0A0Alt-click an item: price history|r")

  add(now() .. "logging the messages sent and received until the end of the session")
  C_Timer.NewTicker(2, updateStatus) -- the channel joins a while after login
end

function ns:ToggleShareLog()
  if not frame then
    build()
    frame:Show()
  elseif frame:IsShown() then
    frame:Hide()
  else
    frame:Show()
  end
end

-- Events from Sync.lua --------------------------------------------------------------------------------------------

ns:Listen("SHARE_SENT", function(_, faction, entries, bytes)
  if not frame then return end
  add(("%s%ssent|r %s: %d prices, %d bytes"):format(now(), GREEN, faction, #entries, bytes))
  addEntries(entries)
  updateStatus()
end)

ns:Listen("SHARE_RECEIVED", function(_, sender, faction, entries, added, bytes)
  if not frame then return end
  add(("%s%sreceived|r from %s, %s: %d prices (%d new), %d bytes"):format(now(), BLUE, sender, faction, #entries,
                                                                           added, bytes))
  addEntries(entries)
  updateStatus()
end)

ns:Listen("SHARE_SEND_FAILED", function(_, result)
  add(("%s%ssend failed|r (%s)"):format(now(), RED, result))
end)

ns:Listen("SHARE_UNREADABLE", function(_, sender, bytes)
  add(("%s%sunreadable message|r from %s, %d bytes (another version?)"):format(now(), RED, sender, bytes))
  updateStatus()
end)

ns:Listen("SHARE_PEERS", function(_, name, online)
  if not name then return end -- sharing off: SHARE_STATE says it
  if online then
    add(("%s%s|r online"):format(now(), name))
  else
    add(("%s%s%s|r offline (nothing heard from them for a while)"):format(now(), GREY, name))
  end
  updateStatus()
end)

ns:Listen("SHARE_STATE", function()
  add(now() .. "sharing " .. (ns.db.share and "on" or "off"))
  updateStatus()
end)
