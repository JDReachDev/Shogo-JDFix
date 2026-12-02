SHOGO-JDFIX - Shogo: Mobile Armor Division on Windows 11: unlocked FPS, widescreen, raw mouse, fairer enemy aim
===============================================================================================================

For the Steam/GOG version 2.2.

WHAT IT DOES
- Unlocks the FPS without speeding up the game. Normally, above 100 FPS the
  game logic (AI, scripts, cutscenes, dialogue) runs faster than real time.
  This fix patches server.dll so the logic always advances in real time, while
  rendering runs free (144, 240, unlimited...).
- Downloads dgVoodoo2 2.87.6 from its official release and installs it
  (DirectX 6 translated to DirectX 11): stable fullscreen, no crash at startup,
  precise FPS limit and VSync.
- Sets the resolution to your desktop resolution.
- Correct widescreen (Hor+): same vertical view as the original 4:3, more view
  at the sides, correct proportions (the game computed the vertical FOV
  linearly, so at 16:9 the picture was cropped and stretched).
- Raw mouse (Client.exe): the engine rebuilt mouse speed from DirectInput
  timestamps (~16 ms resolution) and spread it over frames in whole
  milliseconds, so aiming was jagged at high FPS. Now mouse counts go straight
  to every frame, like in modern games.
  The input buffer also grows from 64 to 1024 events and is emptied every
  frame: with 1000 Hz+ mice, fast moves no longer lose counts (before, they
  turned less than slow ones).
  Mouse movement is spread evenly over the frames (about 12 ms): no more
  "slow-slow-jump" stutter when the mouse rate (e.g. 125 Hz) doesn't match the
  FPS. No counts are lost.
  Sensitivity is set to the lowest menu value (scale 0.00125 in autoexec.cfg),
  which with raw counts feels like a modern game.
- Fairer enemy aim. In the original game enemies shoot you the instant they
  see you (e.g. when you step out from a corner) and never miss while you
  move. Now they need a short reaction time before the first shot, and their
  aim trails a moving player slightly. Both are set per difficulty in
  ShogoFix_Aim.ini (game folder): run "Aim Settings.bat", change the values,
  save and close Notepad. 0 = original game. Defaults (seconds):
    Easy Lag 0.15 Reaction 0.50 | Normal Lag 0.10 Reaction 0.40
    Hard Lag 0.05 Reaction 0.25 | Very Hard 0 / 0 (original)
- Music works again (AM18.dll: dslite.dll -> dsound.dll).

INSTALL
1. Close the game.
2. Double-click Install.bat.
3. Choose the FPS. Your monitor's refresh rate is detected automatically and
   the recommended choice (ENTER) is 3 FPS below it (e.g. 97 on 100 Hz, 141 on
   144 Hz): responsive mouse like in modern games, ideal with G-Sync/FreeSync.
   Other options: V-Sync at the monitor's refresh rate, 144, 240, unlimited or
   a custom value.
An internet connection is needed the first time: dgVoodoo2 is downloaded from
its author's official GitHub page and verified (SHA-256) before use.
The game is found automatically (Steam, GOG, registry). If it isn't, you are
asked to pick the folder. Before changing anything, the installer checks that
the files are those of version 2.2 and saves a copy in ShogoFix_Backup.

Command line (optional):
  Install.bat -Silent           (fully automatic, recommended limit)
  Install.bat -Fps 240 -VSync 0 -Silent
  Install.bat -Fps 0            (unlimited FPS)
  Install.bat -GameDir "D:\Games\Shogo"

UNINSTALL
Double-click Uninstall.bat: the original files come back and dgVoodoo2 is
removed.

NOTES
- Do NOT force antialiasing or anisotropic filtering in dgVoodooCpl: they break
  the menus (striped background, empty submenus).
- To change the FPS limit after installing, run Install.bat again, or edit
  FPSLimit in dgVoodoo.conf.
- G-Sync/FreeSync monitors: for the most responsive mouse pick a limit 3 FPS
  below the refresh rate (e.g. 97 on 100 Hz, 141 on 144 Hz). Above the refresh
  rate the driver's V-Sync queues frames and the mouse reaches the screen
  ~40 ms late instead of ~10-15 ms.
- In the launcher, under "Display...", "dgVoodoo DX API Layer" must be
  selected.
