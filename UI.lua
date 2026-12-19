-- Small strip above the auction house frame: a progress bar saying what the scan is doing and for how long, and the
-- scan button. Hovering the bar shows more detail.
--
-- The bar fills over the whole scan (downloading and reading the auctions 0-90%, then completing the gear links
-- 90-100%). The server doesn't say how many auctions are coming: the download's progress is against the house's last
-- own scan (prices from other players don't say how many auctions there were). Without one ("First scan"), and until
-- the first auctions come, there's no way to know how far along it is: a block slides across the bar instead, with the
-- time ticking, so it never looks frozen.
local _, ns = ...

local READ_SHARE = 0.9 -- part of the bar for reading the auctions, the rest for the gear links
local SLOW_WAIT = 15 -- seconds without data before the tooltip suggests why (the first auctions come in ~1s)
local COLOR = {
  running = {0.25, 0.55, 1},
  done = {0.2, 0.8, 0.2},
  failed = {0.85, 0.2, 0.2},
}

-- The scan shown, nil when idle: {start, finish, state, progress (0..1), detail, result ("done", "failed"), summary}
local run
local strip

local function clock(s)
  s = math.floor(s)
  return ("%d:%02d"):format(math.floor(s / 60), s % 60)
end

-- Bar text and tooltip lines.
local function texts(self)
  local now = GetTime()
  if not run then
    local last = self.ahFaction and self:LastScan(self:HouseKey(self.ahFaction))
    if not last then return "No scan yet", {"No full scan of this auction house yet."} end
    return ("Last scan %s ago"):format(self:Age(last[1])),
           {("Last scan %s ago: %s auctions, %s items."):format(self:Age(last[1]), self:Num(last[2]), self:Num(last[3]))}
  end
  local elapsed = clock((run.finish or now) - run.start)
  if run.result == "done" then return ("Done in %s"):format(elapsed), {run.summary} end
  if run.result == "failed" then return ("Failed after %s"):format(elapsed), {run.detail} end
  if run.state == "waiting" then
    local waited = now - run.start
    local lines = {
      "Waiting for the server to start sending the auctions (usually a second or two).",
      ("Gives up in %s."):format(clock(math.max(0, self.SCAN_DATA_WAIT - waited))),
    }
    if waited > SLOW_WAIT then
      lines[#lines + 1] = "|cFFFFD100Slow: another addon (AHDB, Auctionator) may have scanned in the last 15 min.|r"
    end
    return ("Waiting for server - %s"):format(elapsed), lines
  end
  local pct = math.floor((run.progress or 0) * 100)
  if run.state == "reading" then
    -- the one part a closed AH loses
    local warn = "|cFFFFD100Keep the auction house open until the download ends: closing it loses the scan.|r"
    local got = run.total or 0
    if (run.expected or 0) == 0 then
      return ("First scan - %s"):format(elapsed),
             {("First scan of this auction house: %s auctions so far."):format(self:Num(got)), warn}
    end
    return ("Scanning %d%% - %s"):format(pct, elapsed),
           {("Scanning the auctions: %s of about %s"):format(self:Num(got), self:Num(run.expected)), warn}
  end
  local what = run.state == "links" and "Processing gear" or "Saving"
  return ("%s %d%% - %s"):format(what, pct, elapsed), {run.detail}
end

local function render(self)
  local f = strip
  if not (f and f:IsShown()) then return end
  local bar = f.bar
  -- no way to know how far along: waiting for the first auctions, or a first scan's download
  local waiting = run and not run.result and
                    (run.state == "waiting" or (run.state == "reading" and (run.expected or 0) == 0))
  bar.marquee:SetShown(waiting)
  local c = COLOR[run and run.result or "running"]
  bar:SetStatusBarColor(c[1], c[2], c[3])
  bar.marquee:SetVertexColor(c[1], c[2], c[3])
  bar:SetValue(run and (run.result and 1 or run.progress) or 0)
  local text = texts(self)
  bar.text:SetText(text)

  if self.scanState then
    f.button:SetText("Scanning")
    f.button:SetEnabled(false)
  else
    local left = self:ScanCooldownLeft()
    f.button:SetText(left > 0 and clock(left) or "Scan")
    f.button:SetEnabled(left == 0)
  end
end

local function showTooltip(self)
  local _, lines = texts(self)
  GameTooltip:SetOwner(strip.bar, "ANCHOR_TOP")
  GameTooltip:SetText("BetterAHDB full scan")
  for _, line in ipairs(lines) do GameTooltip:AddLine(line, 1, 1, 1, true) end
  GameTooltip:Show()
end

local function create(self)
  local f = CreateFrame("Frame", "BetterAHDBScanStrip", AuctionHouseFrame)
  f:SetSize(300, 22)
  f:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "TOPRIGHT", 0, 2)

  f.button = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  f.button:SetSize(80, 22)
  f.button:SetPoint("RIGHT")
  f.button:SetScript("OnClick", function() self:StartScan() end)

  -- the bar sits BORDER px inside a tooltip-style border, as tall as the button
  local BORDER = 3
  local bar = CreateFrame("StatusBar", nil, f)
  bar:SetPoint("TOPLEFT", BORDER, -BORDER)
  bar:SetPoint("BOTTOMRIGHT", f.button, "BOTTOMLEFT", -4 - BORDER, BORDER)
  bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  bar:SetMinMaxValues(0, 1)
  bar:SetClipsChildren(true)
  bar.bg = bar:CreateTexture(nil, "BACKGROUND")
  bar.bg:SetAllPoints()
  bar.bg:SetColorTexture(0, 0, 0, 0.75)
  -- a frame of its own above the bar: the bar clips its children
  bar.border = CreateFrame("Frame", nil, f, "BackdropTemplate")
  bar.border:SetPoint("TOPLEFT", bar, -BORDER, BORDER)
  bar.border:SetPoint("BOTTOMRIGHT", bar, BORDER, -BORDER)
  bar.border:SetFrameLevel(bar:GetFrameLevel() + 2)
  bar.border:SetBackdrop({edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12})
  bar.border:SetBackdropBorderColor(0.6, 0.6, 0.6)
  bar.marquee = bar:CreateTexture(nil, "ARTWORK")
  bar.marquee:SetTexture("Interface\\TargetingFrame\\UI-StatusBar")
  bar.marquee:SetSize(50, 22 - 2 * BORDER)
  bar.marquee:Hide()
  bar.text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  bar.text:SetPoint("CENTER")
  bar:SetScript("OnEnter", function() showTooltip(self) end)
  bar:SetScript("OnLeave", function() GameTooltip:Hide() end)
  f.bar = bar

  -- redraw 10 times a second (the clocks), slide the marquee every frame
  local acc = 1
  f:SetScript("OnUpdate", function(_, dt)
    if bar.marquee:IsShown() then
      local w = bar.marquee:GetWidth()
      bar.marquee:ClearAllPoints()
      bar.marquee:SetPoint("LEFT", bar, "LEFT", (GetTime() * 120) % (bar:GetWidth() + w) - w, 0)
    end
    acc = acc + dt
    if acc < 0.1 then return end
    acc = 0
    render(self)
    if GameTooltip:IsOwned(bar) then showTooltip(self) end
  end)
  f:SetScript("OnShow", function() render(self) end)
  strip = f
end

ns:Listen("AH_SHOW", function(self)
  if not AuctionHouseFrame then return end
  if not strip then create(self) end
  -- a finished scan from an earlier visit isn't shown again: the idle text has its summary
  if not self.scanState then run = nil end
  render(self)
end)

ns:Listen("SCAN_STATE", function(self, state)
  local now = GetTime()
  if state == "waiting" then run = {start = now, progress = 0, expected = self.scan and self.scan.expected or 0} end
  if not run then return end
  if state then
    run.state = state
    if state == "saving" then run.detail = "Saving the prices." end
  else
    run.finish = now
  end
  render(self)
end)

ns:Listen("SCAN_PROGRESS", function(self, read, total, expected)
  if not run then return end
  run.total, run.expected = total, expected
  if expected > 0 then run.progress = READ_SHARE * math.min(1, read / expected) end
  render(self)
end)

ns:Listen("SCAN_LINKS", function(self, _, missing, gear)
  if not run then return end
  local p = gear == 0 and 1 or (gear - missing) / gear
  run.progress = READ_SHARE + (1 - READ_SHARE) * p
  run.detail = ("Processing gear for suffix prices: %s of %s"):format(self:Num(gear - missing), self:Num(gear))
  render(self)
end)

ns:Listen("SCAN_DONE", function(self, _, _, stats)
  if not run then return end
  run.result = "done"
  run.summary = ("%s auctions, %s items, %s suffix variants saved."):format(self:Num(stats.auctions),
                                                                             self:Num(stats.items),
                                                                             self:Num(stats.variants))
  render(self)
end)

ns:Listen("SCAN_FAILED", function(self, why)
  if not run then return end
  run.result = "failed"
  run.detail = "|cFFFF4040" .. why .. "|r"
  render(self)
end)
