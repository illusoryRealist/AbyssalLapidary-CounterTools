# CounterTools — Abyssal Lapidary QoL Mod

A UE4SS Lua mod for **Abyssal Lapidary** that turns repetitive counter and workbench tool usage into a draggable toolbar. It only removes busywork: vanilla values, drop rates, polish floor, and gem identification time are left unchanged.

Tested on Steam Windows game **v1.0.7** (UE 5.7). Version **v1.12.0**.

> **Creation and publishing notice**: This mod was created and published by AI.

## Features

- **Toolbars and settings**: draggable toolbars appear at the counter and workbench with separate saved positions; workbench actions stay on one row while low-frequency switches fold under "Settings".
- **Auto / one-click detection**: reads relic, corruption, and activation results and summarizes hit counts; optional auto-detect waits for ores to settle on the counter, then runs coating, detection, and loupe identification automatically and skips ores already identified at the same size; only owned detectors run and missing tools are disabled with a hint. Results are saved per ore and survive restarts; cutting marks readings as "before-cut readout, re-detect to refresh".
- **Surface coloring**: shows outer-surface colors with in-game codex names, no x-ray; cancel while sampling, then toggle "Hide Coloring / Show Coloring" without resampling; kept across purchases and storage.
- **Whetstone polish-all**: enabled on the workbench by default; one repair with a vanilla whetstone polishes all repairable faces (including small damaged areas on large multi-facet surfaces) with the vanilla ~8% per-face damage floor and durability cost. Sandpaper is unchanged.
- **Precision chisel and hand drill**: optional precision chisel auto-stop, same-ore chaining, and hand drill single-strike; stops after a selection is cut through, chains same-ore selections, pauses on a different or unconfirmed ore, and strikes once per hand drill press; ordinary tools are unaffected.
- **Coping saw plane assist**: a plane bar appears on the workbench while holding the coping saw; switch between straight and 45° diagonal cuts, step through all nine planes in order, or flip the feed side. Keyboard rotate and flip controls also advance through planes in order facing the current view; controls are locked while the saw is locked or cutting.
- **Gem pre-cut preview**: When an overweight facetable gem is on the workbench, the Pre-cut Gem panel previews plans for one to three pieces. Adjust the weight limit per piece and rank plans by power, estimated value, or retained weight. While holding the coping saw, align and lock onto a suggested split plane and see clearance or intersection warnings. The mod does not cut for you.
- **Merchant purchase toolbar**: "Max Quantity" and "Buy All" in tea merchant and hardware store windows; the confirm view shows total cost and insufficient/unreadable balance states; closing restores the counter toolbar.
- **Automatic loupe identification**: identifies truly exposed gems and mineral outcrops one by one without x-ray or identifying inner minerals through an outer layer, keeping vanilla observation time and codex, merchant investigation, and anomaly triggers; cancellable, and names any blocking window.
- **Outfit auto-switch**: bind saved adornment presets on the character adornment page for workbench, consumables, faceting, selling, and buying; clicking a preset cycles and saves it, with clear and remembered position; switching runs once when entering the matching scene or picking up a matching tool, the character sell page and delivery/commission page also trigger the sell preset, stays silent when jewelry is unchanged, and both auto-switch and prompt notice can be turned off. The coping saw and blowtorch trigger the consumables preset.
- **Ore source**: purchases, storage, counter inspections, and Mineral Hunter deliveries record the source merchant (including the hunter); the info card shows "Source: ...", saved with detection records across restarts.
- **Crusher assist**: a draggable panel appears on the ore crusher page with "Auto-start before sleep" (starts crushing before sleeping when idle with pending ores) and "Remember pulverize" (keeps pulverize enabled after reset); panel position is remembered separately.
- **Status and persistence**: a shared status line shows progress, missing tools, loupe progress, and messages; positions, switches, and presets save automatically; detection, source, and color readings are stored separately in `Scripts\detections.dat` (up to 2000 entries), not in game saves.

## Install

Download from the Releases page:

- **`CounterTools-v1.12.0-OneClick.zip`** — recommended; bundles the UE4SS experimental build and installs via `Install.cmd`.
- **`CounterTools-v1.12.0.zip`** — scripts only, for players who already have UE4SS.

One-click steps:

1. Close the game completely.
2. Extract the whole archive.
3. Run `Install.cmd`. It locates the game from Steam libraries; if that fails, drag the game root folder (the one containing `GCMC`) or the `Win64` folder into the window and press Enter.
4. Launch the game and sit at the counter or workbench.

The installer keeps an existing UE4SS installation, other mods, and the existing `settings.lua`. Old mod files are backed up to `GCMC\Binaries\Win64\CounterTools-Backups\`.

Manual install: install [UE4SS experimental build `UE4SS_v3.0.1-998-g32d8a381`](https://github.com/UE4SS-RE/RE-UE4SS/releases/download/experimental/UE4SS_v3.0.1-998-g32d8a381.zip) into `GCMC\Binaries\Win64\`, copy `CounterTools` into `GCMC\Binaries\Win64\ue4ss\Mods\CounterTools`, and make sure `ue4ss\Mods\mods.txt` contains `CounterTools : 1`.

Uninstall with `Uninstall.cmd`, or delete `ue4ss\Mods\CounterTools` after closing the game.

## Limitations

- Single-player only; untested alongside other UE4SS mods that hook the same functions.
- Back up saves first (`%LOCALAPPDATA%\GCMC\Saved\SaveGames`). Detection and color readings are stored in `Scripts\detections.dat` inside the mod folder; delete that file to clear them.
- Surface coloring is an outer-surface approximation and may miss tiny bevels or deep recesses.
- The loupe identifies visible gems and mineral outcrops only; it does not x-ray through rock or sealed cavities and conservatively skips a spot when neither material name nor color can be confirmed; it is not a pixel-for-pixel render comparison.
- Polish-all keeps the vanilla ~8% damage floor and does not repair gems to 0%.
- Precision chisel auto-stop locks the selection at mouse-down; release the button to pick a new cell. Precision chisel auto-stop, same-ore chaining, and hand drill precision mode depend on internal interfaces for game v1.0.7 and may need updating after a game patch.
- Same-ore chaining pauses instead of striking when the next selection's ore type cannot be confirmed.
- Coping saw plane assist depends on game v1.0.7 saw fields and blueprint events and may need updating after a game patch; vanilla cutting rules and durability costs are unchanged.
- Crusher assist depends on game v1.0.7 crusher, bed, and UI events and may need updating after a game patch; vanilla outputs, timings, and ore costs are unchanged.
- Pre-cut power and prices are estimates; actual results depend on cutting and faceting.
- The merchant purchase toolbar supports the tea merchant and hardware store only.
- Outfit auto-switch requires saved adornment presets in the game; a deleted or renamed preset causes that switch to fail and logs the reason. Sell, buy, and tool-based triggers rely on game v1.0.7 UI states and may need updating after a game patch.
- Check `GCMC\Binaries\Win64\ue4ss\UE4SS.log` for lines tagged `[CounterTools]`.

## License

MIT. See [LICENSE](LICENSE). UE4SS is MIT-licensed by its authors; its license is included in the one-click package. Abyssal Lapidary is © Light Worm / XD. This is an unofficial mod.
