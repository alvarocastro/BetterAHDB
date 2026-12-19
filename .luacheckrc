std = "lua51"
max_line_length = 120
self = false
exclude_files = {".release/", "Libs/"}

-- Globals the addon defines.
globals = {
  "BetterAHDB",
  "BetterAHDBDB",
  "SLASH_BETTERAHDB1",
  "SLASH_BETTERAHDB2",
  "SlashCmdList",
  "UISpecialFrames",
}

-- WoW API and globals the addon only reads.
read_globals = {
  "Ambiguate",
  "AuctionHouseFrame",
  "C_AddOns",
  "C_AuctionHouse",
  "C_ChatInfo",
  "C_CurrencyInfo",
  "C_CVar",
  "C_GameRules",
  "C_Item",
  "C_Timer",
  "ChatFrame_RemoveChannel",
  "CreateFrame",
  "CreateSettingsListSectionHeaderInitializer",
  "date",
  "debugprofilestop",
  "Enum",
  "ERR_CHAT_PLAYER_NOT_FOUND_S",
  "GameFontHighlightSmall",
  "GameLimitedMode_IsActive",
  "GameTooltip",
  "GameTooltip_Hide",
  "GetChannelName",
  "GetCurrentRegionName",
  "GetCursorPosition",
  "GetServerTime",
  "GetTime",
  "hooksecurefunc",
  "IsAltKeyDown",
  "IsInGuild",
  "IsShiftKeyDown",
  "IsTrialAccount",
  "IsVeteranTrialAccount",
  "JoinChannelByName",
  "JoinTemporaryChannel",
  "LeaveChannelByName",
  "LibStub",
  "LIGHTBLUE_FONT_COLOR",
  "NUM_CHAT_WINDOWS",
  "securecallfunction",
  "Settings",
  "SetItemRef",
  "TooltipDataProcessor",
  "UIParent",
  "UnitFactionGroup",
  "UnitName",
  "wipe",
}
