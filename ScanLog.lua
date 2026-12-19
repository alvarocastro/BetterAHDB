-- Scan debug log, with the debug setting on (/bahdb debug): where a full scan spends its time and what's lost when
-- it's cut. A window (/bahdb scanlog, opens by itself when a scan starts) with a line per step: phase times, the
-- reading's batches (CPU per batch, fps), the gear links' passes, the replicate and item info events, and the replicate
-- entries there are when the AH opens and closes. Keeps counting the events for LINGER s after
-- the scan ends. The lines are also saved (BetterAHDBDB.scanLog.lines, the last MAX_SAVED), readable after a /reload.
-- While downloading it logs, once a second, how many entries came and were read, and samples entries to check they
-- keep their index and content; at the end, the entries' order (sorted by itemID? then a cut scan could keep the
-- items it read in full).
local _, ns = ...

local W, H = 640, 360
local MIN_W, MIN_H = 360, 180
local MAX_SAVED = 2000
local LINGER = 60
local MAX_SAMPLES = 40
-- SCAN_DONE's listeners in the order they're added (the .toc's order of the files, then the plugins)
local LISTENERS = {"Database (compaction)", "UI", "Graph", "Sync", "ScanLog", "Crafting"}

local frame
local s -- the current or last scan: see SCAN_STATE "waiting"
local tracking = 0 -- bumped per scan, so an old linger timer stops

local function saved()
  ns.sv.scanLog = ns.sv.scanLog or {}
  local st = ns.sv.scanLog
  st.lines = st.lines or {}
  return st
end

local function entries()
  return C_AuctionHouse and C_AuctionHouse.GetNumReplicateItems and C_AuctionHouse.GetNumReplicateItems() or -1
end

local function since(t) return t and ("%.2fs"):format(t - s.start) or "-" end

local function sig(idx)
  local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(idx)
  return ("%s x%s %s"):format(tostring(itemID), tostring(count), tostring(buyout))
end

local function debugOn() return ns.db and ns.db.debug end

local function log(msg, ...)
  if not debugOn() then return end
  if select("#", ...) > 0 then msg = msg:format(...) end
  local line = date("%H:%M:%S ") .. (s and ("+%7.2fs  "):format(GetTime() - s.start) or "") .. msg
  local lines = saved().lines
  lines[#lines + 1] = line
  while #lines > MAX_SAVED do table.remove(lines, 1) end
  if frame then frame.log:AddMessage(line) end
end

-- Window --------------------------------------------------------------------------------------------------------------

local function savePlace(f)
  local p, _, rp, x, y = f:GetPoint()
  saved().pos = {p, rp, x, y}
end

local function build()
  frame = CreateFrame("Frame", "BetterAHDBScanLog", UIParent, "BackdropTemplate")
  local maxW, maxH = UIParent:GetWidth(), UIParent:GetHeight()
  local size = saved().size or {W, H}
  frame:SetSize(math.max(MIN_W, math.min(maxW, size[1])), math.max(MIN_H, math.min(maxH, size[2])))
  local pos = saved().pos
  if pos then
    frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
  else
    frame:SetPoint("RIGHT", -40, 0)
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
  frame:SetResizeBounds(MIN_W, MIN_H, maxW, maxH)
  frame:SetClampedToScreen(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(f)
    f:StopMovingOrSizing()
    savePlace(f)
  end)
  table.insert(UISpecialFrames, "BetterAHDBScanLog")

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
    saved().size = {frame:GetSize()}
  end)

  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -6, -6)

  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 20, -18)
  title:SetText("BetterAHDB scan debug")

  local log = CreateFrame("ScrollingMessageFrame", nil, frame)
  log:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
  log:SetPoint("BOTTOMRIGHT", -22, 42)
  log:SetFontObject(GameFontHighlightSmall)
  log:SetJustifyH("LEFT")
  log:SetFading(false)
  log:SetMaxLines(MAX_SAVED)
  log:EnableMouseWheel(true)
  log:SetScript("OnMouseWheel", function(f, delta)
    if IsShiftKeyDown() then
      if delta > 0 then f:ScrollToTop() else f:ScrollToBottom() end
    else
      for _ = 1, 3 do if delta > 0 then f:ScrollUp() else f:ScrollDown() end end
    end
  end)
  frame.log = log
  for _, line in ipairs(saved().lines) do log:AddMessage("|cFF808080" .. line .. "|r") end

  local clear = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  clear:SetText("Clear")
  clear:SetSize(70, 20)
  clear:SetPoint("BOTTOMLEFT", 18, 16)
  clear:SetScript("OnClick", function()
    log:Clear()
    wipe(saved().lines)
  end)

  local note = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  note:SetPoint("LEFT", clear, "RIGHT", 10, 0)
  note:SetPoint("RIGHT", -28, 0)
  note:SetJustifyH("LEFT")
  note:SetText("Grey: earlier sessions. Saved on /reload. Wheel scrolls, Shift-wheel to top / bottom.")
end

local function open()
  if not frame then build() end
  frame:Show()
end

function ns:ToggleScanLog()
  if frame and frame:IsShown() then frame:Hide() else open() end
end

ns:AddCommand("scanlog", function(self) self:ToggleScanLog() end, "scanlog - scan timings window (logs with debug on)")

-- Events --------------------------------------------------------------------------------------------------------------

local ev = CreateFrame("Frame")
for _, e in ipairs({"REPLICATE_ITEM_LIST_UPDATE", "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT"}) do
  pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, e)
  if not (s and s.tracking) then return end
  local now = GetTime()
  if e == "REPLICATE_ITEM_LIST_UPDATE" then
    s.updates = s.updates + 1
    s.lastUpdate = now
    local n = entries()
    if not s.firstUpdate then
      s.firstUpdate, s.nFirst = now, n
      log("first REPLICATE_ITEM_LIST_UPDATE: %s entries, %.0f fps", ns:Num(n), GetFramerate())
    end
    s.nMin, s.nMax = math.min(s.nMin or n, n), math.max(s.nMax or n, n)
  else
    s.itemInfo = s.itemInfo + 1
    s.lastItemInfo = now
  end
end)

local function eventsText()
  return ("replicate updates %d (last at %s, entries %s..%s), item info events %d (last at %s)"):format(s.updates,
    since(s.lastUpdate), ns:Num(s.nMin or 0), ns:Num(s.nMax or 0), s.itemInfo, since(s.lastItemInfo))
end

ns:Listen("AH_SHOW", function(self)
  log("AH opened (%s): replicate entries %s, %.0f fps", self.ahFaction or "?", self:Num(entries()), GetFramerate())
  C_Timer.After(2, function()
    if self.ahOpen then log("AH open 2s: replicate entries %s", self:Num(entries())) end
  end)
end)

ns:Listen("AH_CLOSED", function(self)
  log("AH closed: replicate entries %s", self:Num(entries()))
  C_Timer.After(1, function() log("AH closed 1s: replicate entries %s", self:Num(entries())) end)
end)

-- Once a second while downloading: the count, what's read, and samples (an entry each tick) compared at the end, to
-- confirm entries keep their index and content once there.
local function tick()
  local n = entries()
  local prev = s.nTick or 0
  s.nTick = n
  if n < prev then s.shrank = true end
  if n > 0 and #s.samples < MAX_SAMPLES then
    if #s.samples == 0 then s.samples[1] = {0, sig(0)} end
    if n - 1 > s.samples[#s.samples][1] then s.samples[#s.samples + 1] = {n - 1, sig(n - 1)} end
  end
  log("download: %s entries (+%s), read %s, %d batches, CPU %.0f ms (batch max %.1f ms), %.0f fps", ns:Num(n),
      ns:Num(n - prev), ns:Num(s.read or 0), s.batches, s.cpu, s.cpuMax, GetFramerate())
end

local function compare(when)
  if #s.samples == 0 then return log("streaming check %s: no samples", when) end
  local n, same, diffs = entries(), 0, {}
  for _, p in ipairs(s.samples) do
    local now = p[1] < n and sig(p[1]) or "gone"
    if now == p[2] then
      same = same + 1
    elseif #diffs < 5 then
      diffs[#diffs + 1] = ("#%d %s -> %s"):format(p[1], p[2], now)
    end
  end
  log("streaming check %s: %d of %d sampled entries unchanged (indexes %d..%d); the count %s", when, same, #s.samples,
      s.samples[1][1], s.samples[#s.samples][1], s.shrank and "SHRANK at some point" or "only grew")
  for _, d in ipairs(diffs) do log("  changed: %s", d) end
end

local function stopTicker()
  if s and s.ticker then
    s.ticker:Cancel()
    s.ticker = nil
  end
end

ns:Listen("SCAN_STATE", function(self, state)
  local now = GetTime()
  if state == "waiting" then
    stopTicker()
    tracking = tracking + 1
    if not debugOn() then
      s = nil -- nothing measured nor logged for this scan
      return
    end
    s = {start = now, tracking = true, updates = 0, itemInfo = 0, batches = 0, cpu = 0, cpuMax = 0, samples = {}}
    open()
    log("==== scan of %s started, %.0f fps, replicate entries before the request %s, last scan's count %s",
        self.scan and self.scan.house or "?", GetFramerate(), self:Num(entries()),
        self:Num(self.scan and self.scan.expected or 0))
    s.ticker = C_Timer.NewTicker(1, tick)
    return
  end
  if not s then return end
  if state then
    s.phase = state
    if state == "reading" then
      s.readStart = now
      log("first entries after %.2fs: %s; reading them as they come, %d ms per frame", now - s.start,
          self:Num(entries()), self.FRAME_BUDGET_MS or 0)
    elseif state == "links" then
      s.linksStart = now
    elseif state == "saving" then
      stopTicker()
      s.saveStart = now
    end
    return
  end
  stopTicker()
  s.finish = now
  local id = tracking
  C_Timer.After(LINGER, function()
    if id ~= tracking or not s then return end
    s.tracking = false
    log("%ds after the end: %s; replicate entries now %s", LINGER, eventsText(), self:Num(entries()))
  end)
end)

ns:Listen("SCAN_TRACE", function(self, kind, a, b, c, d)
  if not s then return end
  local now = GetTime()
  if kind == "batch" then
    -- a = read, b = there so far, c = ms
    s.batches = s.batches + 1
    s.cpu = s.cpu + c
    s.cpuMax = math.max(s.cpuMax, c)
    s.read, s.total = a, b
  elseif kind == "order" then
    -- a = runs of the same itemID, b = descents (an itemID lower than the one before), c = descents at a block's
    -- start, d = GetTime() of the count's last growth
    local n = s.total or 0
    s.readEnd, s.runs = now, a
    log("download complete: %s entries (%s), last growth at %s, ended %.2fs after it", self:Num(n),
        n % 1024 == 0 and "a multiple of 1024" or ("last block %d"):format(n % 1024), since(d), now - (d or now))
    log("entry order: %s runs of the same itemID, %s descents (%s at a block's start) -> %s", self:Num(a), self:Num(b),
        self:Num(c), b == 0 and "SORTED by itemID" or (c == b and "sorted within each block" or "not sorted"))
    compare("at the end")
  elseif kind == "recorded" or kind == "suffixes" then
    -- a = CPU ms preparing, b = frames, c = ms writing (one frame)
    if kind == "recorded" then
      log("reading: %d batches, CPU %.0f ms (batch avg %.1f, max %.1f ms), %.1f entries/ms of CPU", s.batches, s.cpu,
          s.cpu / math.max(s.batches, 1), s.cpuMax, (s.total or 0) / math.max(s.cpu, 1))
    end
    log("saved the %s prices: prepared in %d frames (CPU %.0f ms, %.2fs), written in %.0f ms (one frame)",
        kind == "recorded" and "itemID" or "suffix", b, a, now - (s.saveStart or now), c)
  elseif kind == "listeners" then
    -- a = ms, b = ms per listener (Core.lua), in the order they were added
    local parts = {}
    for i, ms in ipairs(b or {}) do parts[i] = ("%s %.0f"):format(LISTENERS[i] or ("#" .. i), ms) end
    log("SCAN_DONE listeners: %.0f ms (%s)", a, table.concat(parts, ", "))
  end
end)

ns:Listen("SCAN_LINKS", function(self, pass, missing, gear)
  if not s then return end
  log("links pass %d: %s of %s gear auctions linked, %s missing (replicate updates so far %d, last at %s)", pass,
      self:Num(gear - missing), self:Num(gear), self:Num(missing), s.updates, since(s.lastUpdate))
end)

ns:Listen("SCAN_DONE", function(self, _, _, stats)
  if not s then return end
  local now = GetTime()
  log("DONE in %.2fs: first entries %s, download and reading %s, links %s | %s auctions, %s items, %s variants",
      now - s.start, s.readStart and ("%.2fs"):format(s.readStart - s.start) or "-",
      s.readEnd and s.readStart and ("%.2fs"):format(s.readEnd - s.readStart) or "-",
      s.linksStart and ("%.2fs"):format(now - s.linksStart) or "-", self:Num(stats.auctions), self:Num(stats.items),
      self:Num(stats.variants))
  log("  so far: %s", eventsText())
end)

ns:Listen("SCAN_FAILED", function(self, why)
  if not s then return end
  log("FAILED during %s: %s; replicate entries now %s; %s", s.phase or "?", why, self:Num(entries()), eventsText())
end)
