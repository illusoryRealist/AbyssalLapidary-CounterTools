# CounterTools — Abyssal Lapidary QoL Mod

A UE4SS Lua mod for **Abyssal Lapidary** that turns repetitive counter and workbench tool usage into a draggable toolbar. It only removes busywork: vanilla values, drop rates, polish floor, and gem identification time are left unchanged.

Tested on Steam Windows game **v1.0.7** (UE 5.7). Version **v1.7.1**.

> **Creation and publishing notice**: This mod was created and published by AI.

## Features

- **Draggable toolbars** at the counter and workbench, with independent saved positions and a compact two-row workbench layout; toggles cover floating readings, surface color, precision chisel auto-stop, same-ore chaining, hand drill precision mode, and outfit auto-switch. Positions and toggles persist in `settings.lua`.
- **One-click detection**: reads relic, corruption, and activation results for every displayed ore (including the one being inspected) or the current workbench ore. Owned detectors are detected automatically: only owned channels run, and buttons are disabled with a hint when the matching tool is missing; the completion message lists the channels used.
- **Surface coloring**: shows outer-surface colors with in-game codex names, without x-ray vision; the button changes to "Cancel Coloring" while sampling. Cached across purchases and storage. Counter and workbench visibility are saved independently.
- **Post-cut readout marker**: after an ore is cut, previous detection results are marked "before-cut readout, re-detect to refresh" and the mark clears after detection runs again.
- **Whetstone polish-all**: enabled on the workbench by default; after the first real repair with a vanilla whetstone, polishes the remaining repairable faces under vanilla rules, including small damaged areas on large multi-facet surfaces, keeping the ~8% per-face damage floor and per-face durability cost. Sandpaper is unchanged.
- **Precision chisel auto-stop**: on the workbench (enabled by default), holding the precision chisel locks the selected voxel so repeated strikes stay on that cell. Each strike keeps vanilla damage, timing, and durability; the lock stops automatically when the cell is chiseled through or the mouse button is released. Ordinary chisels, drills, and whetstones are unaffected.
- **Same-ore chaining**: off by default and requires Precision chisel auto-stop; after a selection is chiseled through, it checks the next selection and continues when it is the same ore type, pauses on a different or unconfirmed ore and resumes when returning to the same ore, and ends on mouse release.
- **Hand drill precision mode**: when enabled on the workbench, holding the hand drill performs only one strike per press, stops automatically after the hit, and allows another strike after releasing the mouse button. Other tools are unaffected.
- **Merchant purchase toolbar**: appears when the tea merchant or hardware store item window is open. The draggable toolbar offers a "Max Quantity" toggle and a "Buy All" button. With Max Quantity enabled, clicking an item buys its full stock once, and automatic row changes after a purchase do not buy the next item; Buy All first shows the total cost and, after confirmation, buys every in-stock item at maximum quantity, stopping if the balance is insufficient or stock changes. The counter toolbar returns when the shop window closes. The toolbar position and Max Quantity setting are saved.
- **Outfit auto-switch**: the character adornment page gains a configurable panel that binds saved adornment presets to workbench (chiseling), consumables, faceting, selling, and buying outfits, with save, clear, and a remembered panel position. With auto-switch enabled, the mod switches once when entering the workbench, faceting table, sell/delivery screens, backdoor auction area, or merchant ore list, or when picking up chiseling or consumable tools; unchanged jewelry stays silent. A "Switch prompt" toggle controls the non-click-blocking on-screen notice.
- **Shared status line**: the bottom line of the toolbar shows status messages, polish progress, and missing-tool hints, color-coded for normal, complete, and warning states.
- **Automatic loupe identification**: identifies truly exposed gems and mineral outcrops on the current ore one by one and does not misidentify an inner mineral through an outer mineral layer, keeping vanilla observation time and skill bonuses and triggering the codex, merchant investigation, and anomaly events normally; reports checked stones, newly identified count, and "no new outcrop" results; names the open window blocking a run when applicable; can be cancelled at any time.

## Install

Download from the Releases page:

- **`CounterTools-v1.7.1-OneClick.zip`** — recommended; bundles the UE4SS experimental build and installs via `Install.cmd`.
- **`CounterTools-v1.7.1.zip`** — scripts only, for players who already have UE4SS.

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
- The loupe identifies visible gems and mineral outcrops only; it does not x-ray through rock or sealed cavities and conservatively skips a spot when neither material name nor color can be confirmed; it is not a pixel-for-pixel render comparison.
- Polish-all keeps the vanilla ~8% damage floor and does not repair gems to 0%.
- Precision chisel auto-stop locks the selection at mouse-down; release the button to pick a new cell. Precision chisel auto-stop, same-ore chaining, and hand drill precision mode depend on internal interfaces for game v1.0.7 and may need updating after a game patch.
- Same-ore chaining pauses instead of striking when the next selection's ore type cannot be confirmed.
- The merchant purchase toolbar supports the tea merchant and hardware store only.
- Outfit auto-switch requires saved adornment presets in the game; a deleted or renamed preset causes that switch to fail and logs the reason. Sell, buy, and tool-based triggers rely on game v1.0.7 UI states and may need updating after a game patch.
- Check `GCMC\Binaries\Win64\ue4ss\UE4SS.log` for lines tagged `[CounterTools]`.

## License

MIT. See [LICENSE](LICENSE). UE4SS is MIT-licensed by its authors; its license is included in the one-click package. Abyssal Lapidary is © Light Worm / XD. This is an unofficial mod.
