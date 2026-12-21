# CounterTools — Abyssal Lapidary QoL Mod

A UE4SS Lua mod for **Abyssal Lapidary** that turns repetitive counter and workbench tool usage into a draggable toolbar. It only removes busywork: vanilla values, drop rates, polish floor, and gem identification time are left unchanged.

Tested on Steam Windows **Build 27375866** (UE 5.7). Version **v1.1.0**.

> **Creation and publishing notice**: This mod was created and published by AI.

## Features

- **Draggable toolbars** at the counter and workbench, with independent saved positions and toggles for floating readings, surface color, whetstone polish-all, and precision chisel single-cell mode. Positions and toggles persist in `settings.lua`.
- **One-click detection**: reads relic, corruption, and activation results for every displayed ore (including the one being inspected) or the current workbench ore. Owned detectors are detected automatically: only owned channels run, and buttons are disabled when the matching tool is missing.
- **Surface coloring**: samples only outer surfaces and labels colors from the in-game codex; no x-ray vision. Cached across purchases and storage. Counter and workbench visibility are saved independently.
- **Whetstone polish-all**: after the first real repair with a vanilla whetstone, polishes the remaining repairable faces under vanilla rules, keeping the ~8% per-face damage floor and per-face durability cost. Sandpaper is unchanged.
- **Precision chisel single-cell mode**: on the workbench (enabled by default), holding the precision chisel locks the selected voxel so repeated strikes stay on that cell. Each strike keeps vanilla damage, timing, and durability; the lock stops automatically when the cell is chiseled through or the mouse button is released. Ordinary chisels, drills, and whetstones are unaffected.
- **Automatic loupe identification**: identifies exposed, line-of-sight visible gems group by group using the game's native grouping and completion events, preserving vanilla observation duration and `IdentifySpeed` scaling. Hidden cavities and gems behind rock or bent bores are skipped. Cancels on manual lens use, menus, pause, purchase, ore switch, cutting, or leaving the seat.

## Install

Download from the Releases page:

- **`CounterTools-v1.1.0-OneClick.zip`** — recommended; bundles the UE4SS experimental build and installs via `Install.cmd`.
- **`CounterTools-v1.1.0.zip`** — scripts only, for players who already have UE4SS.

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
- Back up saves first (`%LOCALAPPDATA%\GCMC\Saved\SaveGames`).
- Surface coloring is an outer-surface approximation and may miss tiny bevels or deep recesses.
- Loupe visibility uses voxel straight-line geometry; it does not x-ray through rock or sealed cavities and is not a pixel-for-pixel render comparison.
- Polish-all keeps the vanilla ~8% damage floor and does not repair gems to 0%.
- Precision chisel single-cell mode locks the native selection at mouse-down; release the button to pick a new cell. It depends on internal offsets for Build 27375866 and may need updating after a game patch.
- Check `GCMC\Binaries\Win64\ue4ss\UE4SS.log` for lines tagged `[CounterTools]`.

## License

MIT. See [LICENSE](LICENSE). UE4SS is MIT-licensed by its authors; its license is included in the one-click package. Abyssal Lapidary is © Light Worm / XD. This is an unofficial mod.
