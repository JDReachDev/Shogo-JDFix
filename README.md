# Shogo-JDFix

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/JDReach)

**Shogo: Mobile Armor Division (1998) on Windows 11, playing like a modern game.**
Unlocked FPS with the game logic still running in real time, raw mouse input with no lag, correct Hor+ widescreen, fairer enemy aim, and working music. One double-click installs it on the Steam/GOG version.

---

## What it fixes

| Problem in the original game | What the fix does |
|---|---|
| Above ~100 FPS the whole game (AI, scripts, cutscenes, dialogue) runs **faster than real time** | `server.dll` patch: the game logic always advances in real time, whatever the frame rate |
| Crashes and broken fullscreen on modern Windows | installs **dgVoodoo2** (DirectX 6 → DirectX 11), downloaded from its author's official page |
| Mouse aim is jagged at high FPS: the engine rebuilt mouse speed from DirectInput timestamps (~16 ms resolution) | `Client.exe` patch: **raw mouse counts** go straight to every frame |
| Fast flicks turn less than slow moves with 1000 Hz+ mice (input buffer overflow) | input buffer 64 → 1024 events, emptied every frame |
| "Slow-slow-jump" camera when the mouse rate (e.g. 125 Hz) and FPS don't line up | movement spread evenly over the frames (~12 ms), no counts lost |
| Widescreen is cropped and stretched (Vert-) | **Hor+**: same vertical view as the original 4:3, more view at the sides, correct proportions |
| Enemies shoot you the instant you step out from a corner, and track you perfectly while you move | **enemy aim fix** (game code in `SHOGO.REZ`): a short reaction time before an enemy's first shot, and aim that trails a moving player slightly. Tunable per difficulty |
| No music on modern Windows | `AM18.dll` points to `dsound.dll` instead of the missing `dslite.dll` |
| ~40 ms input lag when FPS exceed the refresh rate (the driver queues frames) | installer detects your monitor and suggests a cap 3 FPS below its refresh rate (e.g. 97 on 100 Hz) |

## Install

1. Install Shogo from Steam or GOG (version 2.2) and close it.
2. Download this repository: **Code → Download ZIP** (or the zip in *Releases*) and extract it anywhere.
3. Double-click **`Install.bat`** and press Enter to accept the recommended FPS cap.

That's it: start the game from Steam as usual.

The installer finds the game on its own (Steam libraries, GOG, registry), checks that every byte it changes is the original one (a different version is refused, nothing is modified), backs up the original files in `ShogoFix_Backup`, downloads dgVoodoo2 2.87.6 from [the official GitHub release](https://github.com/dege-diosg/dgVoodoo2/releases) and verifies its SHA-256, then applies the patches and sets resolution, FPS cap and mouse.
An internet connection is needed the first time (for dgVoodoo2). If the game folder is in `Program Files`, run `Install.bat` as administrator.

Command line (optional):
```
Install.bat -Silent                      fully automatic, recommended cap
Install.bat -Fps 240 -VSync 0 -Silent
Install.bat -Fps 0                       no FPS limit
Install.bat -GameDir "D:\Games\Shogo"
```

## Enemy aim settings

In the original game, on the normal difficulty and above, enemies hit you the very moment they see you and never miss a moving target. The fix gives them two human limits, set separately for each difficulty:

- **Lag**: enemies aim where you were this many seconds ago. It only matters while you move: higher = more of their shots land behind you.
- **Reaction**: pause before an enemy's first shot after it spots you. Enemies that are already shooting keep their normal rhythm.

| Difficulty (Easy / Normal / Hard / Very Hard) | Lag | Reaction |
|---|---|---|
| Easy | 0.15 s | 0.50 s |
| Normal | 0.10 s | 0.40 s |
| Hard | 0.05 s | 0.25 s |
| Very Hard | 0 (original) | 0 (original) |

To change them, close the game and double-click **`Aim Settings.bat`**: Notepad opens `ShogoFix_Aim.ini` (in the game folder); change the values (0 to 3 seconds), save and close Notepad, and they are applied. 0 means the original game behaviour.

## Uninstall

Double-click **`Uninstall.bat`**: the original files come back and dgVoodoo2 is removed.

## Notes

- **G-Sync / FreeSync monitor:** keep the cap a few FPS below the refresh rate (the default). Above it the driver's V-Sync queues frames and the mouse reaches the screen ~40 ms late instead of ~10-15 ms.
- Don't force antialiasing or anisotropic filtering in `dgVoodooCpl.exe`: with LithTech they break the menus.
- Mouse sensitivity is set to the lowest menu value (`scale 0.00125`), which with raw counts feels like a modern game. Re-running the installer sets it again.
- To change the FPS cap later, run `Install.bat` again or edit `FPSLimit` in `dgVoodoo.conf`.

## How it works / rebuilding the patches

`files/patches.json` lists every change: file, offset, original bytes, new bytes. `tools/build_patches.py` generates it from the original game files and documents each patch (needs Python 3, `pefile`, `keystone-engine`):
```
pip install pefile keystone-engine
python tools/build_patches.py "C:\path\to\original\Shogo"
```

## Support

If this fix brought the game back for you, you can buy me a coffee on [Ko-fi](https://ko-fi.com/JDReach).

## Credits

- **JDReach**: this fix. Sister project: [Blood2-JDFix](https://github.com/JDReachDev/Blood2-JDFix).
- [dgVoodoo2](http://dege.freeweb.hu/) by Dege: not included, downloaded from its official release.
- Shogo: Mobile Armor Division © Monolith Productions. This is an unofficial fan patch, not affiliated with the rights holders. It contains no game files: you need your own copy of the game.

