-- Options panel (Options > AddOns > BetterAHDB, or /bahdb config) and the on/off slash commands, for BetterAHDB and its
-- plugins. Whoever owns a setting declares it with AddSettings once its saved table exists; the value stays in that
-- table (the plugin's own SavedVariables), the panel and /bahdb only change it, both through SetSetting, so onChange
-- runs whichever was used.
local addonName, ns = ...

-- Blizzard's Settings panel; without it (an older client) there is no panel and the commands still work.
local hasPanel = Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterAddOnSetting and
                   Settings.CreateCheckbox and true

local categories = {} -- owner (addon name) -> Settings category
local layouts = {} -- owner -> its category's layout (for section headers)
local registry = {} -- owner -> key -> {spec = spec, db = table, setting = Settings setting or nil, init = its control}

-- Created on first use: BetterAHDB's own, then plugins' as subcategories of it (BetterAHDB declares its settings in its
-- ADDON_LOADED, before any plugin loads).
local function category(owner, title)
  if not hasPanel then return nil end
  if not categories[addonName] then
    categories[addonName], layouts[addonName] = Settings.RegisterVerticalLayoutCategory("BetterAHDB")
    Settings.RegisterAddOnCategory(categories[addonName])
  end
  if not categories[owner] then
    categories[owner], layouts[owner] = Settings.RegisterVerticalLayoutSubcategory(categories[addonName],
                                                                                   title or owner)
  end
  return categories[owner]
end

local function onOff(v) return v and "on" or "off" end

-- Changes a setting declared with AddSettings, as the panel does: runs its onChange and fires
-- SETTING_CHANGED(owner, key, value). False when the value was already that (nothing runs).
function ns:SetSetting(owner, key, value)
  local r = registry[owner] and registry[owner][key]
  if not r then error(("BetterAHDB: no setting %s of %s"):format(tostring(key), tostring(owner)), 2) end
  if r.db[key] == value then return false end
  if r.setting then
    r.setting:SetValue(value) -- writes db[key] and calls changed() below, also refreshing the panel if it's open
  else
    r.db[key] = value
    r.changed(value)
  end
  return true
end

-- On while the setting and every parent above it are on.
local function enabled(r, owner)
  while r do
    if not r.db[r.spec.key] then return false end
    r = r.spec.parent and registry[owner][r.spec.parent]
  end
  return true
end

-- One setting of AddSettings (cat: the panel's category, nil without the panel).
local function addSetting(self, owner, cat, db, spec)
  local key = spec.key
  if db[key] == nil then db[key] = spec.default end
  local r = {spec = spec, db = db}
  r.changed = function(value)
    if spec.onChange then securecallfunction(spec.onChange, self, value) end
    self:Fire("SETTING_CHANGED", owner, key, value)
  end
  registry[owner][key] = r
  if cat then
    r.setting = Settings.RegisterAddOnSetting(cat, owner .. "_" .. key, key, db, type(spec.default), spec.label,
                                              spec.default)
    r.setting:SetValueChangedCallback(function(_, value) r.changed(value) end)
    if not spec.options then
      r.init = Settings.CreateCheckbox(cat, r.setting, spec.tooltip)
    elseif Settings.CreateDropdown and Settings.CreateControlTextContainer then
      r.init = Settings.CreateDropdown(cat, r.setting, function()
        local container = Settings.CreateControlTextContainer()
        for _, o in ipairs(spec.options) do container:Add(o[1], o[2]) end
        return container:GetData()
      end, spec.tooltip)
    end
    local parent = spec.parent and registry[owner][spec.parent]
    if r.init and parent and parent.init and r.init.SetParentInitializer then
      r.init:SetParentInitializer(parent.init, function() return enabled(parent, owner) end)
    end
  end
  if spec.command and not spec.options then
    self:AddCommand(spec.command, function(b, rest)
      b:SetSetting(owner, key, b:ParseOnOff(rest, db[key]))
      b:Print("%s: %s", spec.label, onOff(db[key]))
    end, spec.command .. " [on|off] - " .. (spec.label:gsub("^%u", string.lower)))
  end
end

-- owner: the addon name of whoever declares them (...'s first value); title: the panel's subcategory for a plugin's
-- settings (BetterAHDB's own go in the main category), the addon name when nil; db: the table the values are kept in,
-- already loaded (call it from ADDON_LOADED or later). Each spec:
--   key = the field of db,          label = the checkbox's text,      tooltip = optional, longer explanation,
--   default = value when db has none (written into db now),
--   onChange = optional fn(B, value) after it changed,
--   command = optional /bahdb command name: "<command> [on|off]" sets or toggles it (on/off settings only),
--   options = optional {{value, text}, ...}: a dropdown instead of a checkbox, the value being one of them,
--   parent = optional key of an on/off setting declared before: this one is greyed out in the panel while that one
--            (or any setting above it) is off.
-- A spec {header = text} instead starts a section in the panel, and {button = text, label = ..., tooltip = optional,
-- onClick = fn(B)} adds a button (only in the panel: give it a command of its own too).
-- Returns the Settings category, for a plugin that adds other controls to it
-- (nil without the panel). Can be called again for the same owner: the settings go after the ones before.
function ns:AddSettings(owner, title, db, specs)
  local cat = category(owner, title)
  registry[owner] = registry[owner] or {}
  for _, spec in ipairs(specs) do
    if spec.header then
      if layouts[owner] and CreateSettingsListSectionHeaderInitializer then
        layouts[owner]:AddInitializer(CreateSettingsListSectionHeaderInitializer(spec.header))
      end
    elseif spec.button then
      if layouts[owner] and CreateSettingsButtonInitializer then
        layouts[owner]:AddInitializer(CreateSettingsButtonInitializer(spec.label, spec.button, function()
          spec.onClick(self)
        end, spec.tooltip, true))
      end
    else
      addSetting(self, owner, cat, db, spec)
    end
  end
  return cat
end

function ns:OpenSettings()
  local cat = category(addonName)
  if not cat then return self:Print("this game client has no options panel: use /bahdb's commands") end
  Settings.OpenToCategory(cat:GetID())
end

ns:AddCommand("config", function(self) self:OpenSettings() end, "config - options panel")
