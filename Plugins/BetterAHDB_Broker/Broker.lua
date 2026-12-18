-- BetterAHDB plugin: LibDataBroker data source, for Titan Panel, ChocolateBar, Bazooka, ElvUI...: the number of other
-- players sharing prices online now (BetterAHDB's Sync.lua). Tooltip: who they are and the session's numbers; click:
-- the sharing log window. Without a display addon nothing shows.
local addonName = ...
local B = BetterAHDB
if not B:RegisterPlugin(addonName, 1) then return end

local ldb = LibStub("LibDataBroker-1.1")

local GREY = "|cFF808080"

local obj = ldb:NewDataObject("BetterAHDB", {
  type = "data source",
  label = "AH peers",
  text = "-",
  icon = "Interface\\Icons\\INV_Misc_Coin_02",
})

local function update()
  if not B.db.share then
    obj.text = GREY .. "off|r"
    return
  end
  local n = B:SharePeers()
  obj.text = n == 1 and "1 peer" or (n .. " peers")
end

local function ago(s)
  s = math.floor(s)
  return s < 60 and (s .. "s ago") or (math.floor(s / 60) .. "m ago")
end

function obj.OnTooltipShow(tt)
  tt:AddLine("BetterAHDB price sharing")
  if not B.db.share then
    tt:AddLine("Sharing off: /bahdb share on", 1, 1, 1)
    return
  end
  local n, list = B:SharePeers()
  local online = n == 0 and "No other player" or (n == 1 and "1 other player" or (n .. " other players"))
  tt:AddLine(online .. " online", 1, 1, 1)
  for _, p in ipairs(list) do tt:AddDoubleLine("  " .. p[1], ago(p[2]), 1, 1, 1, 0.5, 0.5, 0.5) end
  tt:AddLine(" ")
  tt:AddLine(B:ShareStatus(), 0.6, 0.6, 0.6, true)
  tt:AddLine(" ")
  tt:AddLine("Click: log of the messages sent and received", 0.6, 0.9, 1)
end

function obj.OnClick() B:ToggleShareLog() end

B:Listen("LOGIN", update)
B:Listen("SHARE_PEERS", update)
B:Listen("SHARE_STATE", update)
