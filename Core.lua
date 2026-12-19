-- BetterAHDB core: namespace, event dispatch, saved variables, chat output and slash commands.
-- Every other file gets the same namespace table (ns) from the addon's varargs.
local addonName, ns = ...
_G.BetterAHDB = ns

ns.prefix = "|cFF99E5FFBetterAHDB:|r "
-- ns.version: see Plugins below (the packager substitutes @project-version@ with the release tag; a source checkout
-- keeps the placeholder and says "dev")

-- Choices for the color of each tooltip line's label (the price itself is white) and of the stack size after it:
-- {value, name, hex RRGGBB}. Yellow is the tooltip's usual label color.
ns.colorChoices = {
  {"yellow", "Yellow", "ffd100"},
  {"white", "White", "ffffff"},
  {"grey", "Grey", "a0a0a0"},
  {"green", "Green", "1eff00"},
  {"lightblue", "Light blue", "87abff"}, -- the game's LIGHTBLUE_FONT_COLOR (set from it below)
  {"cyan", "Cyan", "99e5ff"},
  {"blue", "Blue", "3a9bff"},
  {"orange", "Orange", "ff8000"},
  {"purple", "Purple", "c77dff"},
}
if LIGHTBLUE_FONT_COLOR and LIGHTBLUE_FONT_COLOR.GenerateHexColor then
  ns.colorChoices[5][3] = LIGHTBLUE_FONT_COLOR:GenerateHexColor():sub(3) -- "ffRRGGBB"
end
local colors = {}
for _, c in ipairs(ns.colorChoices) do colors[#colors + 1] = {c[1], ("|cff%s%s|r"):format(c[3], c[2])} end

-- BetterAHDB's own settings: the options panel's main page and the /bahdb on/off commands (see Settings.lua)
ns.settingSpecs = {
  {header = "Scanning"},
  {key = "autoScan", label = "Full scan when opening the AH", command = "autoscan", default = true,
   tooltip = "When the 15 min cooldown is over. Holding Shift while opening the AH skips it."},

  {header = "Item tooltips"},
  {key = "vendor", label = "Vendor price", command = "vendor", default = true,
   tooltip = "What a vendor pays for the item, in place of the game's own \"Sell Price\" line. Not shown for "
     .. "items vendors don't buy, nor when BetterVendorPrice is installed (it shows the vendor prices then)."},
  {key = "vendorColor", label = "Vendor color", options = colors, default = "yellow", parent = "vendor"},
  {key = "tooltip", label = "Auction price", command = "tooltip", default = true,
   tooltip = "The lowest price at your faction's auction house, from the last scan."},
  {key = "ahColor", label = "Auction color", options = colors, default = "yellow", parent = "tooltip"},
  {key = "scanInfo", label = "Scan age and quantity listed", command = "scaninfo", default = true, parent = "tooltip",
   tooltip = "How long ago the price was scanned and how many were listed, next to the auction price."},
  {key = "market", label = "Market value", command = "market", default = false, parent = "tooltip",
   tooltip = "The median of the cheapest 25% of the units listed: what it usually sells for. On random suffix gear, "
     .. "also the range of all the item's suffixes."},
  {key = "typical", label = "7 day range", command = "typical", default = false, parent = "tooltip",
   tooltip = "The usual lowest price - the usual market value over the last 7 days, once there are 3 days with "
     .. "prices."},
  {key = "neutral", label = "Neutral auction price", command = "neutral", default = false, parent = "tooltip",
   tooltip = "The same lines for the neutral auction house."},
  {key = "neutralColor", label = "Neutral auction color", options = colors, default = "yellow", parent = "neutral"},
  {key = "stackColor", label = "Stack size color", options = colors, default = "lightblue",
   tooltip = "The \"x10\" after the labels while holding Shift over a stack."},
  {key = "historyHint", label = "Alt-click hint", command = "hint", default = false, parent = "tooltip",
   tooltip = "An \"Alt-click: price history\" line under the prices."},

  {header = "Scan sharing"},
  {key = "share", label = "Share scans with other players", default = true,
   tooltip = "Players using BetterAHDB share their latest prices with each other all the time, as a peer network, so "
     .. "your prices stay up to date even when you haven't scanned in a while.",
   onChange = function(self) self:ApplyShare() end}, -- its command is Sync.lua's /bahdb share

  {header = "Troubleshooting"},
  {key = "debug", label = "Debug output in chat", command = "debug", default = false},
  {button = "Delete", label = "Delete all price data",
   tooltip = "Deletes every scan and every price received from other players, for all auction houses.",
   onClick = function(self) self:ConfirmWipe() end}, -- also /bahdb wipe (Database.lua)
}

-- Chat output -------------------------------------------------------------------------------------------------------

function ns:Print(msg, ...)
  if select("#", ...) > 0 then msg = msg:format(...) end
  print(self.prefix .. msg)
end

function ns:Debug(msg, ...)
  if not (self.db and self.db.debug) then return end
  if select("#", ...) > 0 then msg = msg:format(...) end
  print("|cFF808080BetterAHDB debug:|r " .. msg)
end

-- Internal callbacks between modules and plugins (not Blizzard events) -----------------------------------------------
-- A handler that errors shows the usual Lua error and the others still run (securecallfunction).
-- LOADED and LOGIN happen once per session: a handler added after they fired (a plugin loads after BetterAHDB) is
-- called right away.

local listeners = {}
local once = {LOADED = false, LOGIN = false} -- name -> false, then the arguments it fired with

function ns:Listen(name, fn)
  listeners[name] = listeners[name] or {}
  table.insert(listeners[name], fn)
  local fired = once[name]
  if fired then securecallfunction(fn, self, unpack(fired, 1, fired.n)) end
end

-- For the scan debug log (ScanLog.lua): ns.listenerMs[i] = ms of SCAN_DONE's i-th listener, the last time.
function ns:Fire(name, ...)
  if once[name] == false then once[name] = {n = select("#", ...), ...} end
  local timed = name == "SCAN_DONE"
  if timed then self.listenerMs = {} end
  for i, fn in ipairs(listeners[name] or {}) do
    local t0 = timed and debugprofilestop()
    securecallfunction(fn, self, ...)
    if timed then self.listenerMs[i] = debugprofilestop() - t0 end
  end
end

-- Blizzard events: any number of handlers per event, each called as fn(ns, ...) -------------------------------------

local frame = CreateFrame("Frame")
local handlers = {}

function ns:On(event, fn)
  if not handlers[event] then
    handlers[event] = {}
    frame:RegisterEvent(event)
  end
  table.insert(handlers[event], fn)
end

frame:SetScript("OnEvent", function(_, event, ...)
  for _, fn in ipairs(handlers[event]) do securecallfunction(fn, ns, ...) end
end)

-- Plugins -----------------------------------------------------------------------------------------------------------
-- A plugin is a separate addon with "## Dependencies: BetterAHDB" that uses the global BetterAHDB. What it can count
-- on is listed in the README ("Writing a plugin"). API_VERSION goes up only when one of those changes in a way that
-- breaks plugins; additions don't change it.

ns.API_VERSION = 1
ns.plugins = {} -- addon name -> version, in load order in pluginOrder
local pluginOrder = {}

local function addonVersion(name)
  local v = C_AddOns.GetAddOnMetadata(name, "Version") or "?"
  return v:find("^@") and "dev" or v
end

ns.version = addonVersion(addonName)

-- Called first thing by every plugin: api is the API_VERSION it was written for. False (with a chat message saying
-- what to update) when it doesn't match: the plugin then does nothing.
function ns:RegisterPlugin(name, api)
  if api ~= self.API_VERSION then
    self:Print("%s is for plugin API %d, this BetterAHDB has %d: update %s", name, api, self.API_VERSION,
               api > self.API_VERSION and "BetterAHDB" or name)
    return false
  end
  self.plugins[name] = addonVersion(name)
  pluginOrder[#pluginOrder + 1] = name
  return true
end

-- Saved variables ---------------------------------------------------------------------------------------------------
-- BetterAHDBDB (account wide) = {
--   settings = see ns.settingSpecs,
--   houses = houseKey -> house data (see Database.lua),
-- }

ns:On("ADDON_LOADED", function(self, name)
  if name ~= addonName then return end
  BetterAHDBDB = BetterAHDBDB or {}
  local sv = BetterAHDBDB
  sv.settings = sv.settings or {}
  sv.houses = sv.houses or {}
  self.sv = sv
  self.db = sv.settings
  self:AddSettings(addonName, nil, sv.settings, self.settingSpecs) -- Settings.lua; fills in the defaults
  self:Fire("LOADED")
end)

ns:On("PLAYER_LOGIN", function(self)
  self.world = self:WorldKey()
  self:Debug("version %s, world %s", self.version, self.world)
  self:Fire("LOGIN")
end)

-- Auction house identity --------------------------------------------------------------------------------------------
-- WoW Forever has no realms: everyone of a region and ruleset (Normal, PvP, RP, RP-PvP, Hardcore) shares the
-- faction auction houses and a neutral one. A house's key is "<region>-<ruleset> <Alliance|Horde|Neutral>",
-- e.g. "na-pve Horde".

local RULESETS = {"RP", "PvP", "Hardcore"}

-- "pve", or the active rulesets among RULESETS joined with "-" ("rp-pvp").
function ns:Ruleset()
  local active = {}
  for _, r in ipairs(RULESETS) do
    local rule = Enum.GameRule and Enum.GameRule[r .. "Ruleset"]
    if rule and C_GameRules and C_GameRules.IsGameRuleActive(rule) then active[#active + 1] = r:lower() end
  end
  return #active > 0 and table.concat(active, "-") or "pve"
end

-- "na", "eu", "kr"...; "xx" when the client doesn't say.
function ns:Region()
  local r = GetCurrentRegionName and GetCurrentRegionName()
  if not r or r == "" then r = C_CVar.GetCVar("portal") end
  r = (r or ""):lower():gsub("[^a-z]", "")
  if r == "us" then return "na" end
  return r ~= "" and r or "xx"
end

function ns:WorldKey() return self:Region() .. "-" .. self:Ruleset() end

-- faction: "Alliance", "Horde" or "Neutral"
function ns:HouseKey(faction) return (self.world or self:WorldKey()) .. " " .. faction end

function ns:PlayerFaction() return UnitFactionGroup("player") or "Neutral" end

-- Slash commands: /bahdb <command> <rest of line> -------------------------------------------------------------------

ns.commands, ns.commandOrder = {}, {}

-- False (and nothing changes) if the command already exists.
function ns:AddCommand(name, fn, help)
  if self.commands[name] then
    self:Print("/bahdb %s is taken, a plugin's command was not added", name)
    return false
  end
  self.commands[name] = {fn = fn, help = help}
  table.insert(self.commandOrder, name)
  return true
end

function ns:Help()
  self:Print("%s, commands:", self.version)
  for _, name in ipairs(self.commandOrder) do print("  |cFF99E5FF/bahdb|r " .. self.commands[name].help) end
  if #pluginOrder > 0 then
    local list = {}
    for i, name in ipairs(pluginOrder) do list[i] = name .. " " .. self.plugins[name] end
    print("  plugins: " .. table.concat(list, ", "))
  end
end

function ns:ParseOnOff(arg, current)
  arg = (arg or ""):lower()
  if arg == "on" then return true end
  if arg == "off" then return false end
  return not current
end

SLASH_BETTERAHDB1 = "/bahdb"
SLASH_BETTERAHDB2 = "/betterahdb"
SlashCmdList["BETTERAHDB"] = function(msg)
  local cmd, rest = (msg or ""):match("^(%S*)%s*(.-)%s*$")
  local c = ns.commands[cmd:lower()]
  if c then
    c.fn(ns, rest)
  else
    ns:Help()
  end
end

ns:AddCommand("help", function(self) self:Help() end, "help - this list")
