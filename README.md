# Shogo-JDFpsFix

**Shogo: Mobile Armor Division (1998) on Windows 11, playing like a modern game.**
Unlocked FPS with the game logic still running in real time, raw mouse input with no lag, correct Hor+ widescreen, and working music. One double-click installs it on the Steam/GOG version.

*Italiano più sotto.*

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
| No music on modern Windows | `AM18.dll` points to `dsound.dll` instead of the missing `dslite.dll` |
| ~40 ms input lag when FPS exceed the refresh rate (the driver queues frames) | installer detects your monitor and suggests a cap 3 FPS below its refresh rate (e.g. 97 on 100 Hz) |

## Install

1. Install Shogo from Steam or GOG (version 2.2) and close it.
2. Download this repository: **Code → Download ZIP** (or the zip in *Releases*) and extract it anywhere.
3. Double-click **`Installa.bat`** and press Enter to accept the recommended FPS cap.

That's it: start the game from Steam as usual.

The installer finds the game on its own (Steam libraries, GOG, registry), checks that every byte it changes is the original one (a different version is refused, nothing is modified), backs up the original files in `ShogoFix_Backup`, downloads dgVoodoo2 2.87.6 from [the official GitHub release](https://github.com/dege-diosg/dgVoodoo2/releases) and verifies its SHA-256, then applies the patches and sets resolution, FPS cap and mouse.
An internet connection is needed the first time (for dgVoodoo2). If the game folder is in `Program Files`, run `Installa.bat` as administrator.

Command line (optional):
```
Installa.bat -Silent                      fully automatic, recommended cap
Installa.bat -Fps 240 -VSync 0 -Silent
Installa.bat -Fps 0                       no FPS limit
Installa.bat -GameDir "D:\Games\Shogo"
```

## Uninstall

Double-click **`Disinstalla.bat`**: the original files come back and dgVoodoo2 is removed.

## Notes

- **G-Sync / FreeSync monitor:** keep the cap a few FPS below the refresh rate (the default). Above it the driver's V-Sync queues frames and the mouse reaches the screen ~40 ms late instead of ~10-15 ms.
- Don't force antialiasing or anisotropic filtering in `dgVoodooCpl.exe`: with LithTech they break the menus.
- Mouse sensitivity is set to the lowest menu value (`scale 0.00125`), which with raw counts feels like a modern game. Re-running the installer sets it again.
- To change the FPS cap later, run `Installa.bat` again or edit `FPSLimit` in `dgVoodoo.conf`.

## How it works / rebuilding the patches

`files/patches.json` lists every change: file, offset, original bytes, new bytes. `tools/build_patches.py` generates it from the original game files and documents each patch (needs Python 3, `pefile`, `keystone-engine`):
```
pip install pefile keystone-engine
python tools/build_patches.py "C:\path\to\original\Shogo"
```

## Credits

- **JDReach**: this fix. Sister project: [Blood2-JDFpsFix](https://github.com/JDReachDev/Blood2-JDFpsFix).
- [dgVoodoo2](http://dege.freeweb.hu/) by Dege: not included, downloaded from its official release.
- Shogo: Mobile Armor Division © Monolith Productions. This is an unofficial fan patch, not affiliated with the rights holders. It contains no game files: you need your own copy of the game.

---

# Italiano

**Shogo: Mobile Armor Division (1998) su Windows 11, giocabile come un gioco moderno.**
FPS sbloccati con la logica di gioco sempre in tempo reale, mouse raw senza ritardo, widescreen Hor+ corretto e musica funzionante. Si installa con un doppio clic sulla versione Steam/GOG.

## Cosa corregge

- **FPS sbloccati senza accelerare il gioco.** Nel gioco originale, sopra i 100 FPS IA, script, cutscene e dialoghi vanno più veloci del tempo reale. Con la patch la logica resta sempre a velocità corretta.
- **dgVoodoo2** (DirectX 6 → DirectX 11): schermo intero stabile, niente crash. Viene scaricato dalla pagina ufficiale del suo autore e verificato.
- **Mouse raw**: i conteggi arrivano diretti a ogni frame, senza la ricostruzione seghettata del motore. Il buffer di input è più grande, quindi i mouse a 1000 Hz e oltre non perdono movimenti. Il movimento è distribuito uniformemente sui frame, quindi niente scatti "lento lento poi veloce".
- **Widescreen Hor+**: stessa visuale verticale del 4:3, più campo ai lati, proporzioni corrette.
- **Musica** di nuovo funzionante.
- **Limite FPS consigliato** calcolato in automatico: 3 FPS sotto la frequenza del monitor (es. 97 su 100 Hz). Il mouse resta reattivo come nei giochi moderni, ideale con G-Sync/FreeSync.

## Installazione

1. Installa Shogo da Steam o GOG (versione 2.2) e chiudilo.
2. Scarica questa repo (**Code → Download ZIP**, oppure lo zip in *Releases*) ed estraila dove vuoi.
3. Doppio clic su **`Installa.bat`**, poi INVIO per il limite FPS consigliato.

L'installer fa tutto da solo:
- trova il gioco;
- controlla che i file siano quelli originali;
- ne fa una copia in `ShogoFix_Backup`;
- scarica e verifica dgVoodoo2;
- applica le patch e imposta risoluzione, FPS e mouse.

Serve internet la prima volta.

## Disinstallazione

Doppio clic su **`Disinstalla.bat`**: tornano i file originali e dgVoodoo2 viene rimosso.

Altri dettagli nel file [LEGGIMI.txt](LEGGIMI.txt).
