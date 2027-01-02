# Changelog

All notable changes to Xius Marks Bar are documented in this file.

## 1.11.2 (2027-01-02)

- Added live XiusCore 3-theme card chrome (`PaintCardChrome` / `ApplyCardChrome`) across `Core.lua` and `Config.lua`.
- Streamlined `Libs/SettingsGlue.lua` to delegate shared styling directly to XiusCore.

## 1.11.1

### Added
- Break timer button/command alongside pull countdown with BigWigs (P^Pull^ / P^Break^) and DBM (D5 PT / BT) addon comm broadcasts, guarded by C_ChatInfo.InChatMessagingLockdown(). 

### Changed
- Non-toggling target marker macros (/tm !N) and localized slash macro globals for target, world, clear, and ping markers.


## 1.11.0

### Added
- Login now opens the target marks row by default.
- Settings option **Open on login** to start on target marks, world markers, pings, or with every row collapsed.
- Chat notices when a target mark is clicked with no target, or without raid leader or assistant permission.

### Changed
- The bar no longer reopens whichever drawer was last used before logout.
- Target marks use Blizzard's secure raid-target action so marking works in combat.

## 1.10.0

### Changed
- Radial ping wheel now triggers on Modifier + Double Left-Click (matching the mark wheel), with automatic migration for saved single-click modifier settings.
- Updated ping wheel settings labels and descriptions.

## 1.8.0

### Changed
- Target-mark and world-marker bars share one left-to-right order: Skull, Cross, Square, Moon, Triangle, Diamond, Circle, Star, then Clear.
- Order is defined once as `MARK_BAR_ORDER`; world markers map through `WORLD_MARK_BY_ICON` so both drawers stay aligned.

## 1.7.0

### Changed
- Ping drawer and ping flywheel spokes use Blizzard ping atlases with circular ring/plate visuals (texture fallbacks when an atlas is missing).
- Header ping button uses the `Ping_Marker_Icon_NonThreat` atlas with a chat-bubble fallback.
- Main TOC `## Interface:` lists `120100, 16001`.
- Ping type colors/rings tuned; `flywheelPings` and `pingWheelModifier` persist through settings writes.

## 1.6.0

### Added
- Separate radial **ping wheel** with its own trigger (default Shift + Left-Click) on units or the ground.
- Settings: Mark wheel trigger vs Ping wheel trigger; enable/disable ping wheel independently.
- Key binding to open the ping wheel.

### Changed
- Mark wheels default to Double Left-Click; ping wheel uses a single modified click so the two do not fight.
- Existing Shift+Double mark users get Alt+Left-Click for pings on first upgrade to avoid a clash.

## 1.5.0

### Added
- Ping drawer on the bar (speech-bubble icon) with Attack, Warning, On My Way, Assist, Look, Threat, and Quick.
- Left-click a ping type, then left-click the world to place (`/ping [@cursor]` place mode).
- Right-click a ping type to ping your current target immediately.
- Key bindings for each ping type; settings toggles under Marks & Wheels.

### Changed
- Header button order is now star (target marks), flag (world marks), ping.
- World-marks header uses the ground-flare icon; ping uses the chat-bubble icon.

## 1.4.8

### Fixed
- World marker left-click uses `/wm N` (no `[@cursor]`) so Blizzard's green ground-target reticle appears; move and left-click the world to place the flare.
- Bar, keybind, and flywheel world spokes share the same placement behavior; right-click still clears that marker; clear-all remains `/cwm all`.

## 1.4.7

### Fixed
- Tooltip SetPoint / anchor-family connection error by clearing GameTooltip points when Marks Bar tooltips hide.

## 1.4.5

### Fixed
- World marker Clear now uses `/cwm all` (Forever ignores `/cwm 0`), so dungeon/party flares clear correctly.
- World markers place at the cursor via `/wm [@cursor] N`.
- Bar and drawer actions no longer call protected APIs from addon Lua (`DoCountdown`, `SetRaidTarget`, `PlaceRaidMarker`); they use pre-armed secure macros (`/countdown`, `/tm`, `/wm`, `/readycheck`, `/rolecheck`).
- Flywheels open at the cursor under non-1.0 UI scale (anchor in `UIParent` space, not raw `WorldFrame` size).
- Saved bar position no longer wiped on load by a false "off screen" check against unscaled `UIParent` size.

### Added
- Separate secure flywheels (`XiusMB_UnitFlywheel` / `XiusMB_WorldFlywheel`) open and mark in combat via restricted `Execute` / `WrapScript`.
- Default flywheel trigger is **Shift + Double Left-Click** (single Shift+click no longer opens the wheel).
- Raid Marks and World Flags drawers toggle in combat (plain target drawer + secure world drawer handlers).

## 1.4.3

### Fixed
- Nil `CF` / `FW` callbacks after namespace packing no longer abort bar create (empty backdrop) or `C_Timer.After` / `hooksecurefunc` Usage errors.
- Host stays hidden until mark buttons are armed; `barFailed` no longer permanently stalls retries.
- Forever `16001` secret / nil raid-target indices are ignored before highlight math.

### Changed
- Shared state lives under `ns.Data` / `ns.State` / `ns.Fn` / `ns.UI` (plus `_CF` / `_FW`); every file stays under 140 file-scope locals.
- Hook paths use re-entrancy guards; TargetFrame remains unhooked (global mouse only).
- Target-frame OnUpdate fallback is throttled to 0.05s; `PLAYER_TARGET_CHANGED` / `RAID_TARGET_UPDATE` / `NAME_PLATE_UNIT_ADDED` unregister when those features are idle.
- Forever TOC is `## Interface: 16001`; both TOCs use `## OptionalDeps: XiusCore` and `Interface\Icons\Ability_Hunter_MarkedForDeath`.

## 1.4.2

### Fixed
- Right-clicking the target frame opens Blizzard's unit menu again (Whisper, Inspect, Trade, Set Focus, Raid Target Icon, and the rest).
- TargetFrame is no longer hooked with `HookScript`. Left double-click uses global mouse monitoring instead, so UnitPopup stays untainted.
- Left double-click on the target frame still opens the radial mark wheel out of combat when the option is enabled.

## 1.4.1

### Fixed
- Double-clicking the target frame or portrait out of combat opens the radial target-mark wheel again.
- Uses `OnDoubleClick` plus a 0.35s `OnMouseDown` / `PostClick` fallback for `SecureUnitButtonTemplate`.
- The wheel still centers on the cursor, and it closes immediately when combat starts.

## 1.4

### Added
- Settings page uses three sub-tabs in Xius Core: General, Marks & Wheels, and Timers & Checks.
- Each target mark (1â€“8), each world marker (1â€“8), and both Clear buttons can be shown or hidden on their own.
- Xius Core mover registration for the Marks Bar unlock flow.
- Profile sync keeps `XMB.db`, `XiusMarksBarDB`, and `XiusUIDB.marks` on the same table when Xius Core switches profiles.
- Queued visibility updates so group and leader rules refresh without extra work every frame.

### Changed
- TOC title uses the gold Xius Marks Bar styling. Main TOC also lists Forever (`16001`) and loads for standard, forever, and camelot.
- `LoadSavedVariablesFirst` is set so account settings are ready before the bar builds.
- Removed leftover XiusUI / XiusUISettingsLib checks. Xius Core is the only settings host.
- Role check uses a secure `/rolepoll` button so it does not hit protected `InitiateRolePoll` blocks.
- Flag and star open options from `PostClick` instead of `OnMouseUp`, which keeps combat toggles clean.
- Mark rows pack only the buttons that are turned on, so the strip stays tight when marks are hidden.
- Secret-value helpers treat a failed `issecretvalue` / `canaccessvalue` call as secret, so Forever never does math on restricted values.

### Fixed
- Layout and position restore wait out combat lockdown instead of fighting secure frames.
- Target-mark highlights skip redraw when the active mark has not changed.
- Mark wheel no longer hooks Blizzard unit frames or `SecureActionButton_OnClick` (those paths tainted party, raid, and mark clicks). Wheel spokes close with an insecure `PostClick` / deferred timer instead.
- Compact unit frame `HookScript` path removed; unit clicks use the secure unit-button hooks only.
- Visibility for group or leader no longer drops the bar when leader/assistant status is unknown.

## 1.3.8

### Added
- Xius Core is required. `/xmb` opens the Marks page in that window.
- Show the bar, and visibility for always, group or instance, or leader or assistant.
- Account settings stay on the same table Xius Core uses for profiles.

### Changed
- The bar wraps the buttons that are turned on. A mark row widens it only while that row is open.
- Key bindings are declared once, in this addon's `Bindings.xml`.

### Fixed
- Starting a new pull cancels the countdown already running, including the Blizzard raid countdown.
- The mark wheel still builds if the client has no portrait mask texture.

## 1.3.7

### Added
- Mark wheel modifier. In `/xmb`, under Mark Wheel, choose Double-click, Shift + double-click, Alt + double-click, or Ctrl + double-click. The chosen key must be held alone. A plain double-click stays the default.

## 1.3.6

### Added
- Radial mark wheel. Double-click a unit, nameplate, or unit frame to mark a target. Double-click the ground to place world markers. Double-click is outside combat. The same wheels open from key bindings during combat.
- Key bindings for every target mark, world marker, both clear buttons, and both wheels. Set them on the addon options page or under Options, Keybindings, AddOns. Every bind starts blank.
- Retail support alongside Forever. The addon loads on modern World of Warcraft (interface 120000â€“120107), World of Warcraft Forever (16000â€“16001), and Camelot.
- The star and the flag can each be hidden. The 5, 10, and 20 second countdowns can each be turned off on their own.
- Addon-list icon.

### Changed
- Target marks use secure raid-target buttons, so placing and clearing a mark works in combat on retail and Forever.
- Click the running countdown again, or right-click it, to cancel. The pull uses the group countdown when you are allowed to start one, and a chat countdown otherwise. Leaders announce on raid warning.
- The options page scrolls, and key binds are set by clicking a box and pressing a key or mouse button.
- World markers report in chat when you are not in a group, or when a raid requires leader or assistant.

### Fixed
- The bar stays where you placed it across UI scale changes and when it grows up or down.
- Option checkboxes draw their own check when the client skin does not.
- Secret unit values inside instances no longer break the bar or the mark wheel.
- If you log in or reload in combat, the bar and the wheel appear when combat ends.

## 1.0.1

### Fixed
- Target marks again use secure `/tm` macros so marking works without protected-function blocks on Forever.
- Removed target-mark highlight updates that read `GetRaidTargetIndex` (secret values on this client caused taint compare errors after every mark).
- World marker buttons no longer use `pressAndHoldAction`, which could fire place/clear twice on one click.
- Target mark macros only apply when you have a living target (no empty-unit fallback).

### Improved
- Shared hover handlers and coalesced layout requests after zoning / UI scale changes to cut avoidable CPU work.
- Stale pull-timer tickers cancel immediately when a new countdown starts.
- Ready-check secure button registers for both mouse-up and mouse-down so it follows client click timing.

## 1.0.0

### Added
- Initial release for World of Warcraft Forever (TOC `16001`).
- Flag / star click-to-expand world and target mark rows.
- Pull timers (5 / 10 / 20), ready check, and role check on the compact bar.
- Movable, scalable bar with options panel and `/xmb` slash commands.
