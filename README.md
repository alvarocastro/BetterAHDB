# BetterAHDB

Auction house scanner for **WoW Forever** (`## Interface: 16001`, modern auction house API).

The idea: the simplicity of [AHDB](https://github.com/mooreatv/AuctionDB) (an addon with no libraries that saves
prices per auction house and shows them in the tooltip) with the full scan of
[Auctionator](https://www.curseforge.com/wow/addons/auctionator) (`C_AuctionHouse.ReplicateItems`, read in batches
per frame so the game doesn't freeze).

## Usage

- Opening the auction house starts a full scan if 15 min have passed since the last one (holding Shift while opening
  skips it). Above the auction house window, a bar shows what the scan is doing and how long it has taken (hover it
  for more detail), next to the button to scan (or how long until you can).
- Item tooltips show the vendor sell price and the lowest price from the last scan at your faction's auction house.
  Options add, each on its own: the market value, the typical 7 day range (median of the daily lowest prices - median
  of the daily market values, once there are at least 3 days with prices), how long ago it was scanned and how many
  were listed, the same lines for the neutral auction house, and an "Alt-click: price history" hint. On random suffix
  gear ("of the Monkey"): that suffix's price (with market value, also an "any suffix" line with all the item's
  suffixes together), or the "any suffix" price if that suffix hasn't been seen yet.
- **Market value:** the median of the cheapest 25% of the units listed (quantity weighted), so dear listings that
  never sell don't pull it up. Fixed and the same for everyone, as it's computed when scanning, saved and shared.
- Each tooltip line's label (Vendor, Auction, Neutral auction) has its own color, chosen in the options (yellow by
  default); prices are white, as `1 [g] 05 [s] 03 [c]`.
- **Alt-click any item** (bags, bank, chat links, merchant, auction house lists) or `/bahdb price <item>` (link,
  itemID, name or part of the name) opens the price history: one bar from the lowest price to the market value per
  scan (Recent) or per day (30 / 180 days), the quantity listed below, the vendor price as a green line, and the 7 and
  30 day market values (medians of the daily ones). Hover a bar for its values. One button per auction house
  (Alliance, Horde, Neutral); on suffix gear, "This suffix only" switches between that suffix and all of them
  together. The window moves, resizes from its corner and closes with Escape.
- The Vendor line replaces the game's own "Sell Price" line (removed while Vendor price is on). No Vendor line for
  items vendors refuse although they have a sell price (Instant Poison in Forever: their own tooltip has no "Sell
  Price" line), nor when BetterVendorPrice is installed: it shows the vendor prices and the game's line stays.
- All tooltip prices are per unit; holding Shift over a stack multiplies them by the stack size (from the game's
  "Sell Price" line, the whole stack's price, so it works in any tooltip that has it; else the bag or bank slot's)
  ("Vendor x10", "Auction x10"; the "x10" in its own color, light blue by default).
- **Shared prices:** players with the addon share prices over a hidden chat channel (`BetterAHDB<world>`, e.g.
  `BetterAHDBnapve`). Each one sends a message with about 30 prices every ~20 s: first the ones from their last scan,
  then everything they have from the last 7 days (their own or received) in shuffled order; one message in 4 is about
  suffix variants. What arrives goes into the history, the graphs and the tooltip (at most one point every 3 h per
  item). Old history is never shared. `/bahdb share` shows what was sent and received this session; `/bahdb share off`
  stops taking part (leaves the channel); `/bahdb share debug` opens a window (movable, resizable) with every message
  sent and received, decoded; it logs until the end of the session. Someone with nothing new to send still sends a
  message with no prices, so others know they're connected; a player nothing has arrived from in 75 s counts as
  disconnected.
- **Options:** in Options → AddOns → BetterAHDB (or `/bahdb config`), in sections (Scanning, Item tooltips, Scan
  sharing, Troubleshooting): a checkbox per on/off option and a dropdown per color, greyed out while the option they
  depend on is off; each plugin has its own below. The on/off ones can also be changed by command
  (`/bahdb autoscan off`).
- `/bahdb` lists the commands: `scan [force]`, `status`, `price`, `share`, `config`, `autoscan`, `vendor`, `tooltip`,
  `market`, `typical`, `scaninfo`, `neutral`, `hint`, `debug`, and the installed plugins'.

## Plugins

Each one is a separate addon, with its own repo and its own CurseForge project (the BetterAHDB zip doesn't include
them).

- **[BetterAHDB_Broker](https://github.com/alvarocastro/BetterAHDB-Broker)**: in **Titan Panel** (or any addon that
  shows LibDataBroker: ChocolateBar, Bazooka, ElvUI), an "AH peers" block with how many other players are sharing
  right now; its tooltip says who and how long ago they sent something, and clicking it opens the
  `/bahdb share debug` window.
- **[BetterAHDB_Crafting](https://github.com/alvarocastro/BetterAHDB-Crafting)**: in the professions window, under
  the materials of the selected recipe (and under Auctionator's lines, if it's installed): what the materials of one
  craft cost, what its result sells for (lowest price from the last scan at your faction's auction house, times the
  quantity it makes) and the profit after the auction house's 5% cut (deposit not included). Each material costs the
  cheaper of the auction house and the merchant. Merchant prices (thread, vials, flux) are recorded when you talk to
  the merchant, with the character's reputation discount (in WoW Forever, 10% from Honored): each character uses the
  lowest price it saw itself, or the undiscounted price another character of the account saw at a merchant of its
  faction or a neutral one. Hovering shows the detail per material: where the price comes from, the discount and the
  other source's price. `/bahdb crafting [on|off]`.

## Writing a plugin

An addon with `## Dependencies: BetterAHDB` in its `.toc`, in its own repo. Its first line of code:

```lua
local B = BetterAHDB
if not B:RegisterPlugin(..., 1) then return end -- 1: the API version it's written for
```

If the version doesn't match `B.API_VERSION`, BetterAHDB says in chat what to update and the plugin does nothing.
`API_VERSION` only goes up when something in this list changes in a way that breaks plugins; adding things doesn't
change it. Anything not in the list is internal and can change without notice.

- Own events, `B:Listen(name, fn)` (fn gets `B` and the arguments): `LOADED` (saved variables ready), `LOGIN`,
  `AH_SHOW`, `AH_CLOSED`, `SCAN_STATE`, `SCAN_PROGRESS`, `SCAN_DONE(houseKey, ts, stats)`, `SCAN_FAILED`,
  `HISTORY_CHANGED(houseKey)`, `SHARE_PEERS`, `SHARE_STATE`, `SETTING_CHANGED(owner, key, value)`. `LOADED` and
  `LOGIN` arrive even if the plugin loads later.
- Blizzard events: `B:On(event, fn)`. An error in one `fn` doesn't stop the others.
- Prices: `B:LastPrice(key, houseKey)`, `B:RecentHistory`, `B:DailyHistory`, `B:Typical(key, houseKey, days)`,
  `B:LastScan(houseKey)`; `B:HouseKey(faction)`, `B:PlayerFaction()`, `B:SuffixKey(link)`, `B:IsGear(itemID)`.
- Utilities: `B:Print`, `B:Debug`, `B:Money`, `B:Age`, `B:Num`, `B:ItemIDFromLink`, `B:VendorPrice`, `B:LoadItems`,
  `B:AddCommand(name, fn, help)`, `B:ParseOnOff`, `B:ShowGraph(itemID, link)`.
- Options: `B:AddSettings(addonName, title, table, specs)`, called from the plugin's `ADDON_LOADED` (with the table
  already loaded), adds a "title" subcategory to BetterAHDB's panel with one checkbox per spec
  (`{key, label, tooltip, default, onChange = fn(B, value), command, options}`); the value lives in `table[key]` (the
  plugin's SavedVariables), `default` is written if it's missing, and `command` creates `/bahdb <command> [on|off]`.
  With `options = {{value, text}, ...}` it's a dropdown instead of a checkbox (no command); with `parent = key` (an
  on/off setting declared before) it's greyed out while that one is off. A spec `{header = text}` starts a section.
  Returns
  the `Settings` category, to add other controls. `B:SetSetting(addonName, key, value)` changes one the way the panel
  does (runs `onChange`); event `SETTING_CHANGED(owner, key, value)`. `B:OpenSettings()`.
- Shared prices: `B.db.share`, `B:SharePeers()`, `B:ShareStatus()`, `B:ToggleShareLog()`.

Each plugin keeps its data in its own SavedVariables (not in `BetterAHDBDB`), so uninstalling it leaves nothing
behind.

## Development

The repos of BetterAHDB and of each plugin, cloned side by side in one folder:

```
BetterAHDB/            # working folder (not a repo): shared .editorconfig, .luacheckrc and link.sh
├── BetterAHDB/
├── BetterAHDB_Broker/
└── BetterAHDB_Crafting/
```

```sh
./link.sh   # symlinks into /Applications/World of Warcraft/_forever_/Interface/AddOns: each folder with its .toc
```

Then `/reload` in game picks up the changes (new files in the `.toc` need a client restart).

| File | What it does |
|---|---|
| `Core.lua` | Namespace, events, internal callbacks, plugin registration, saved variables, auction house key (`na-pve Horde`), commands |
| `Settings.lua` | Options panel (Blizzard's `Settings` API) and on/off commands, for BetterAHDB and the plugins |
| `Util.lua` | Money (small coins, as `1 [g] 05 [s] 03 [c]`) and time formatting, min and market value |
| `Database.lua` | History per auction house: every scan of recent days (last 30 scans, up to 7 days) and a summary per day for 180 days, as text; compaction in batches per frame |
| `Suffix.lua` | Random suffixes: `itemID:bonusIDs` key from the link, retry of missing links |
| `Scan.lua` | Full scan, 15 min cooldown (in a CVar: it lasts as long as the server's limit) |
| `UI.lua` | Scan progress bar and button, above the auction house window |
| `Tooltip.lua` | Prices in the tooltip |
| `Graph.lua` | History window, Alt-click, `/bahdb price` |
| `Sync.lua` | Shared prices: channel, what to send, binary message format (each message 255 bytes, standalone), receiving |
| `ShareLog.lua` | Debug window for shared prices (`/bahdb share debug`) |
| `NetTest.lua` | Temporary prototype for sharing scans between players: `/bahdb nettest size` (size of a compressed scan) and `nettest send [channel\|whisper\|guild] [seconds]` (addon message send limit, measured with your own echo) |
| `Libs/` | LibStub and LibDeflate 1.0.2 (only for `NetTest.lua`), copied as is |

Lint: `luacheck .` (configured in `.luacheckrc`). Packaging uses the BigWigs packager (`.pkgmeta`), which replaces
`@project-version@` with the tag.

## To do

- Fix commodities: `ReplicateItems` misses some of their auctions (8-20% according to AHDB). An empty paged browse
  (Auctionator's other scan) gets the total quantity and the lowest price of each item.
- Saved data size control: with many auction houses and months of history the file can grow past what WoW can load
  ("constant table overflow", seen in AHDB). AHDB first deletes the history of the suffix variants that haven't been
  seen for the longest time.
- Shared prices, trust: today everything that arrives with a valid format is accepted. Still missing: discarding
  prices far from your own or from what others send, and ignoring a player (`/bahdb share ignore`).
- Shared prices, reach: still to test with two characters at once whether the channel limit (1 message/s) is per
  player or for the whole channel, and whether the channel crosses factions.
