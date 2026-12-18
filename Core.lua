-- BetterAHDB core: namespace, event dispatch, saved variables, chat output and slash commands.
-- Every other file gets the same namespace table (ns) from the addon's varargs.
local addonName, ns = ...
_G.BetterAHDB = ns

ns.prefix = "|cFF99E5FFBetterAHDB:|r "
-- ns.version: see Plugins below (the packager substitutes @project-version@ with the release tag; a source checkout
-- keeps the placeholder and says "dev")

-- BetterAHDB's own settings: the options panel's main page and the /bahdb on/off commands (see Settings.lua)
ns.settingSpecs = {
  {key = "autoScan", label = "Full scan when opening the AH", command = "autoscan", default = true,
   tooltip = "When the 15 min cooldown is over. Holding Shift while opening the AH skips it."},
  {key = "tooltip", label = "AH prices in item tooltips", command = "tooltip", default = true},
  {key = "vendor", label = "Vendor sell price in item tooltips", command = "vendor", default = true},
  {key = "share", label = "Share prices with other players of the addon", default = true,
   tooltip = "Over a hidden chat channel. /bahdb share: what was sent and received this session.",
   onChange = function(self) self:ApplyShare() end}, -- its command is Sync.lua's /bahdb share
  {key = "debug", label = "Debug output in chat", command = "debug", default = false},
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

function ns:Fire(name, ...)
  if once[name] == false then once[name] = {n = select("#", ...), ...} end
  for _, fn in ipairs(listeners[name] or {}) do securecallfunction(fn, self, ...) end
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
-- on is listed in the README ("Escribir un plugin"). API_VERSION goes up only when one of those changes in a way that breaks
-- plugins; additions don't change it.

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
