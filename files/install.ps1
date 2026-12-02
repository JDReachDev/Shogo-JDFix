param(
    [string]$GameDir = "",
    [int]$Fps = -1,          # -1 = ask, 0 = no limit, >0 = limit
    [int]$VSync = -1,        # -1 = ask/auto, 0 = off, 1 = on
    [switch]$AimOnly,        # only edit and apply the enemy aim settings
    [switch]$Silent
)

$ErrorActionPreference = "Stop"
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$FixName = "Shogo-JDFix"
$BackupDirName = "ShogoFix_Backup"

function Say($msg, $color = "Gray") { Write-Host $msg -ForegroundColor $color }
function Fail($msg) {
    Say ""
    Say "ERROR: $msg" Red
    if (-not $Silent) { Read-Host "Press ENTER to close" | Out-Null }
    exit 1
}

function Test-GameDir($d) {
    return ($d -and (Test-Path (Join-Path $d "Client.exe")) -and (Test-Path (Join-Path $d "server.dll")) -and (Test-Path (Join-Path $d "SHOGO.REZ")))
}

function Find-GameDir {
    $cands = @()
    $cands += (Split-Path -Parent $Here)
    $cands += (Split-Path -Parent (Split-Path -Parent $Here))
    foreach ($k in "HKLM:\SOFTWARE\WOW6432Node\Monolith Productions\Shogo\1.0", "HKLM:\SOFTWARE\Monolith Productions\Shogo\1.0") {
        try { $cands += (Get-ItemProperty $k -ErrorAction Stop).Install_Path } catch {}
    }
    # Steam libraries
    $steam = $null
    foreach ($k in "HKCU:\Software\Valve\Steam", "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam") {
        try { $p = Get-ItemProperty $k -ErrorAction Stop; if ($p.SteamPath) { $steam = $p.SteamPath }; if ($p.InstallPath) { $steam = $p.InstallPath } } catch {}
    }
    if ($steam) {
        $vdf = Join-Path $steam "steamapps\libraryfolders.vdf"
        $libs = @($steam)
        if (Test-Path $vdf) {
            foreach ($m in [regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"')) { $libs += $m.Groups[1].Value -replace '\\\\', '\' }
        }
        foreach ($l in $libs) { $cands += (Join-Path $l "steamapps\common\Shogo Mobile Armor Division") }
    }
    # GOG
    foreach ($k in "HKLM:\SOFTWARE\WOW6432Node\GOG.com\Games\1207659158", "HKLM:\SOFTWARE\WOW6432Node\GOG.com\Games\1432207027") {
        try { $cands += (Get-ItemProperty $k -ErrorAction Stop).path } catch {}
    }
    foreach ($c in $cands) { if (Test-GameDir $c) { return (Resolve-Path $c).Path } }
    return $null
}

function Pick-Folder {
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Select the Shogo folder (the one with Client.exe)"
    if ($dlg.ShowDialog() -eq "OK") { return $dlg.SelectedPath }
    return $null
}

function Get-DesktopMode {
    $w = 0; $h = 0; $hz = 60
    try {
        $v = Get-CimInstance Win32_VideoController | Where-Object { $_.CurrentHorizontalResolution } | Select-Object -First 1
        $w = [int]$v.CurrentHorizontalResolution; $h = [int]$v.CurrentVerticalResolution; $hz = [int]$v.CurrentRefreshRate
        if ($hz % 5 -eq 4) { $hz++ }   # Windows reports 59/99/143 Hz for 59.94/99.9/143.9: count them as 60/100/144
    } catch {}
    if ($w -le 0) {
        Add-Type -AssemblyName System.Windows.Forms
        $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $w = $b.Width; $h = $b.Height
    }
    if ($hz -le 1) { $hz = 60 }
    return @{ W = $w; H = $h; Hz = $hz }
}

function Set-CfgVar($lines, $name, $value) {
    $pat = '^\s*"' + [regex]::Escape($name) + '"\s'
    $new = '"' + $name + '" "' + $value + '"'
    $found = $false
    $out = foreach ($l in $lines) { if ($l -match $pat) { $found = $true; $new } else { $l } }
    if (-not $found) { $out = @($out) + $new }
    return , @($out)
}

function Set-IniKey($lines, $section, $key, $value) {
    $out = New-Object System.Collections.Generic.List[string]
    $cur = ""; $done = $false
    foreach ($l in $lines) {
        if ($l -match '^\s*\[(.+)\]\s*$') {
            if ($cur -eq $section -and -not $done) { $out.Add(("{0,-36} = {1}" -f $key, $value)); $done = $true }
            $cur = $Matches[1]
        }
        elseif ($cur -eq $section -and $l -match ('^\s*' + [regex]::Escape($key) + '\s*=')) {
            $out.Add(("{0,-36} = {1}" -f $key, $value)); $done = $true; continue
        }
        $out.Add($l)
    }
    if (-not $done) { $out.Add("[$section]"); $out.Add(("{0,-36} = {1}" -f $key, $value)) }
    return , $out.ToArray()
}

# ------------------------------------------------------------------------------------------------
Say ""
Say "  ==============================================" Cyan
Say "    $FixName  -  Shogo: Mobile Armor Division" Cyan
Say "    dgVoodoo2 + unlocked FPS with real-time game logic" Cyan
Say "  ==============================================" Cyan
Say ""

if (-not (Test-GameDir $GameDir)) { $GameDir = Find-GameDir }
if (-not (Test-GameDir $GameDir)) {
    if ($Silent) { Fail "Game folder not found. Use -GameDir." }
    Say "Could not find the game folder automatically." Yellow
    $GameDir = Pick-Folder
    if (-not (Test-GameDir $GameDir)) { Fail "The selected folder does not contain Shogo (Client.exe, server.dll, SHOGO.REZ)." }
}
Say "Game: $GameDir" Green

$running = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -in "Client", "Shogo", "Start" -and $_.Path -and $_.Path.StartsWith($GameDir, [StringComparison]::OrdinalIgnoreCase) }
if ($running) { Fail "The game is running. Close it and try again." }

# Test write access (Program Files needs admin)
try { $t = Join-Path $GameDir "__shogofix_test.tmp"; [IO.File]::WriteAllText($t, "x"); Remove-Item $t } catch {
    Fail "Cannot write to the game folder. Run Install.bat as administrator."
}

# ---- verify every byte patch before touching anything -------------------------------------------
$patches = Get-Content (Join-Path $Here "patches.json") -Raw | ConvertFrom-Json
function HexToBytes($h) { $b = New-Object byte[] ($h.Length / 2); for ($i = 0; $i -lt $b.Length; $i++) { $b[$i] = [Convert]::ToByte($h.Substring($i * 2, 2), 16) }; return , $b }
function BytesEqual($data, $off, $bytes) { for ($i = 0; $i -lt $bytes.Length; $i++) { if ($data[$off + $i] -ne $bytes[$i]) { return $false } }; return $true }
function Read-Range($path, $off, $len) { $fs = [IO.File]::OpenRead($path); try { $b = New-Object byte[] $len; $fs.Position = $off; [void]$fs.Read($b, 0, $len); return , $b } finally { $fs.Dispose() } }

# ---- enemy aim settings (ShogoFix_Aim.ini) -------------------------------------------------------------
# The aim fix reads its two tables (Lag and Reaction, 4 difficulties each) from the patched game
# files; patches.json marks them with "tune". Their values come from ShogoFix_Aim.ini in the game folder:
# Install.bat creates it with the defaults, "Aim Settings.bat" edits it and writes the tables again.
$AimIni = Join-Path $GameDir "ShogoFix_Aim.ini"
$AimDiffs = @("Easy", "Normal", "Hard", "VeryHard")
function Get-AimSettings {
    $set = @{}
    foreach ($p in $patches) {
        if (-not $p.tune -or $set.ContainsKey($p.tune)) { continue }
        $b = HexToBytes $p.new
        $set[$p.tune] = @(0..3 | ForEach-Object { [double][BitConverter]::ToSingle($b, $_ * 4) })
    }
    if (Test-Path $AimIni) {
        $sec = ""
        foreach ($l in Get-Content $AimIni) {
            if ($l -match '^\s*\[(.+?)\]') { $sec = $Matches[1].Trim(); continue }
            if ($l -match '^\s*(Lag|Reaction)\s*=\s*([0-9]*[.,]?[0-9]+)') {
                $i = -1; for ($j = 0; $j -lt $AimDiffs.Count; $j++) { if ($AimDiffs[$j] -eq $sec) { $i = $j } }
                if ($i -lt 0) { continue }
                $v = [double]::Parse($Matches[2].Replace(",", "."), [Globalization.CultureInfo]::InvariantCulture)
                $k = $(if ($Matches[1] -eq "Lag") { "lag" } else { "react" })
                $set[$k][$i] = [Math]::Min(3.0, [Math]::Max(0.0, $v))
            }
        }
    }
    return $set
}
function Write-AimIni($set) {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $out = @(
        "; $FixName - enemy aim settings, in seconds, for each difficulty.",
        ";   Lag      = enemies aim where you were this many seconds ago. It only matters while you",
        ";              move: higher = more of their shots land behind you. 0 = original game.",
        ";   Reaction = pause before an enemy's first shot after it spots you, e.g. when you step out",
        ";              from a corner. 0 = original game (instant). Enemies that are already",
        ";              shooting keep their normal rhythm.",
        "; Values from 0 to 3. To apply changes: close the game and run ""Aim Settings.bat"".")
    for ($i = 0; $i -lt $AimDiffs.Count; $i++) {
        $out += ""
        $out += "[" + $AimDiffs[$i] + "]"
        $out += "Lag      = " + $set["lag"][$i].ToString("0.00", $inv)
        $out += "Reaction = " + $set["react"][$i].ToString("0.00", $inv)
    }
    Set-Content $AimIni $out -Encoding ASCII
}
function Get-AimBytes($set, $kind) {
    $b = New-Object byte[] 16
    for ($i = 0; $i -lt 4; $i++) { [Array]::Copy([BitConverter]::GetBytes([single]$set[$kind][$i]), 0, $b, $i * 4, 4) }
    return , $b
}
function Show-AimSettings($set) {
    for ($i = 0; $i -lt $AimDiffs.Count; $i++) {
        Say ("  {0,-9} Lag {1:0.00} s   Reaction {2:0.00} s" -f $AimDiffs[$i], $set["lag"][$i], $set["react"][$i]) DarkGray
    }
}

if ($AimOnly) {
    # "Aim Settings.bat": edit ShogoFix_Aim.ini, then write the two tables into the patched game files
    $ready = $false
    foreach ($p in $patches) {
        if (-not $p.inplace -or $p.tune) { continue }
        $path = Join-Path $GameDir $p.file
        if (-not (Test-Path $path)) { if ($p.optional) { continue }; $ready = $false; break }
        $new = HexToBytes $p.new
        if (-not (BytesEqual (Read-Range $path ([long]$p.offset) $new.Length) 0 $new)) { $ready = $false; break }
        $ready = $true
    }
    if (-not $ready) { Fail "This version of the fix is not installed yet: run Install.bat first." }
    if (-not (Test-Path $AimIni)) { Write-AimIni (Get-AimSettings) }
    if (-not $Silent) {
        Say "Notepad opens ShogoFix_Aim.ini: change the values, save and close Notepad to apply them." White
        Start-Process notepad.exe -ArgumentList ('"' + $AimIni + '"') -Wait
    }
    $set = Get-AimSettings
    foreach ($p in $patches) {
        if (-not $p.tune) { continue }
        $path = Join-Path $GameDir $p.file
        if (-not (Test-Path $path)) { continue }
        $b = Get-AimBytes $set $p.tune
        $fs = [IO.File]::Open($path, "Open", "ReadWrite")
        try { $fs.Position = [long]$p.offset; $fs.Write($b, 0, $b.Length) } finally { $fs.Dispose() }
    }
    Say "Aim settings applied:" Green
    Show-AimSettings $set
    if (-not $Silent) { Read-Host "Press ENTER to close" | Out-Null }
    exit 0
}
$aimSet = Get-AimSettings

$fileData = @{}
$plan = @()
$inplace = @()
foreach ($p in $patches) {
    if ($p.tune) {
        # enemy aim tables: always written, with the values from the settings file
        if (-not (Test-Path (Join-Path $GameDir $p.file))) { continue }
        $inplace += , @($p.file, [long]$p.offset, (Get-AimBytes $aimSet $p.tune))
        continue
    }
    if ($p.inplace) {
        # big .REZ archive: patched in place, no full copy. Uninstall.bat writes the original bytes back.
        $path = Join-Path $GameDir $p.file
        if (-not (Test-Path $path)) { Fail ("{0} not found. Needs Shogo 2.2 (Steam/GOG). No files were modified." -f $p.file) }
        $orig = HexToBytes $p.orig; $new = HexToBytes $p.new; $o = [long]$p.offset
        $cur = Read-Range $path $o $new.Length
        if (BytesEqual $cur 0 $new) { $state = "already applied" }
        elseif (BytesEqual $cur 0 $orig) { $state = "to apply"; $inplace += , @($p.file, $o, $new) }
        else { Fail ("{0}: unrecognized version (offset 0x{1:X}). Needs Shogo 2.2 (Steam/GOG). No files were modified." -f $p.file, $o) }
        Say ("  [{0}] {1}: {2}" -f $state, $p.file, $p.desc) DarkGray
        continue
    }
    $path = Join-Path $GameDir $p.file
    if (-not $fileData.ContainsKey($p.file)) {
        # re-install / update: start from the original kept in the backup, so a newer patch set
        # replaces the old one instead of being refused
        $bkFile = Join-Path (Join-Path $GameDir $BackupDirName) $p.file
        if (Test-Path $bkFile) { $path = $bkFile }
        $fileData[$p.file] = [IO.File]::ReadAllBytes($path)
    }
    $d = $fileData[$p.file]; $o = [int]$p.offset
    if ($p.grow -and $d.Length -lt [int]$p.grow) {
        # patch appends a new section: the bytes past the original end count as zeros
        $g = New-Object byte[] ([int]$p.grow); [Array]::Copy($d, $g, $d.Length); $fileData[$p.file] = $g; $d = $g
    }
    $orig = HexToBytes $p.orig; $new = HexToBytes $p.new
    if (BytesEqual $d $o $new) { $state = "already applied" }
    elseif (BytesEqual $d $o $orig) { $state = "to apply"; $plan += , @($p.file, $o, $new) }
    else { Fail ("{0}: unrecognized version (offset 0x{1:X}). Needs Shogo 2.2 (Steam/GOG). No files were modified." -f $p.file, $o) }
    Say ("  [{0}] {1}: {2}" -f $state, $p.file, $p.desc) DarkGray
}

# ---- FPS choice -------------------------------------------------------------------------------
$mode = Get-DesktopMode
if ($Fps -lt 0) {
    $rec = [Math]::Max(30, $mode.Hz - 3)
    if ($Silent) { $Fps = $rec; if ($VSync -lt 0) { $VSync = 0 } }
    else {
        Say ""
        Say "Your screen: $($mode.W)x$($mode.H) at $($mode.Hz) Hz" White
        Say "FPS limit (game logic and cutscenes run at the correct speed with any choice):" White
        Say "  1) $rec FPS  (recommended: responsive mouse like in modern games, ideal with G-Sync/FreeSync)"
        Say "  2) V-Sync at $($mode.Hz) Hz  (monitors without G-Sync/FreeSync: no tearing, but a less responsive mouse)"
        Say "  3) 144 FPS"
        Say "  4) 240 FPS"
        Say "  5) No limit"
        Say "  6) Custom value"
        $c = Read-Host "Choice [1]"
        switch ($c) {
            "2" { $Fps = $mode.Hz; $VSync = 1 }
            "3" { $Fps = 144; $VSync = 0 }
            "4" { $Fps = 240; $VSync = 0 }
            "5" { $Fps = 0; $VSync = 0 }
            "6" { $Fps = [int](Read-Host "FPS"); $VSync = 0 }
            default { $Fps = $rec; $VSync = 0 }
        }
    }
}
if ($VSync -lt 0) { $VSync = 0 }

# ---- dgVoodoo2: from files\dgVoodoo if present, else the official release --------------------
# dgVoodoo2 (by Dege, http://dege.freeweb.hu) isn't redistributed with this fix: the installer
# downloads the official release from GitHub and checks it against a known SHA-256.
$DgUrl = "https://github.com/dege-diosg/dgVoodoo2/releases/download/2.87.6/dgVoodoo2_87_6.zip"
$DgSha = "9afa493396feec7108f42a2d97661eef96bbaac5addf0dfb5cfbc3001cd76a0a"
$DgFiles = [ordered]@{ "MS/x86/DDraw.dll" = "DDraw.dll"; "MS/x86/D3DImm.dll" = "D3DImm.dll"; "dgVoodooCpl.exe" = "dgVoodooCpl.exe"; "dgVoodoo.conf" = "dgVoodoo.conf" }
$dg = Join-Path $Here "dgVoodoo"
if (@($DgFiles.Values | Where-Object { -not (Test-Path (Join-Path $dg $_)) }).Count -gt 0) {
    Say "Downloading dgVoodoo2 2.87.6 from the official release (GitHub dege-diosg)..." Cyan
    $zip = Join-Path $env:TEMP "dgVoodoo2_87_6.zip"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = "SilentlyContinue"
        Invoke-WebRequest -Uri $DgUrl -OutFile $zip -UseBasicParsing
    } catch { Fail "dgVoodoo2 download failed ($($_.Exception.Message)). Download it manually from $DgUrl, save it as $zip and try again." }
    if ((Get-FileHash $zip -Algorithm SHA256).Hash.ToLower() -ne $DgSha) { Remove-Item $zip -Force; Fail "the downloaded dgVoodoo2 file does not match the expected one." }
    try { New-Item -ItemType Directory -Force $dg | Out-Null; [IO.File]::WriteAllText((Join-Path $dg ".w"), "") ; Remove-Item (Join-Path $dg ".w") }
    catch { $dg = Join-Path $env:TEMP "dgVoodoo2_87_6"; New-Item -ItemType Directory -Force $dg | Out-Null }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $za = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        foreach ($k in $DgFiles.Keys) {
            $e = $za.Entries | Where-Object { $_.FullName -replace '\\', '/' -eq $k } | Select-Object -First 1
            if (-not $e) { Fail "dgVoodoo2: $k not found in the archive." }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($e, (Join-Path $dg $DgFiles[$k]), $true)
        }
    } finally { $za.Dispose() }
    Say "dgVoodoo2 downloaded and verified" DarkGray
}

# ---- backup -----------------------------------------------------------------------------------
$bk = Join-Path $GameDir $BackupDirName
New-Item -ItemType Directory -Force $bk | Out-Null
$toBackup = @("server.dll", "AM18.dll", "Client.exe", "autoexec.cfg", "DDraw.dll", "D3DImm.dll", "dgVoodoo.conf", "dgVoodooCpl.exe")
$manifestPath = Join-Path $bk "manifest.txt"
$manifest = @{}
if (Test-Path $manifestPath) { foreach ($l in Get-Content $manifestPath) { $kv = $l.Split("|"); $manifest[$kv[0]] = $kv[1] } }
foreach ($f in $toBackup) {
    if ($manifest.ContainsKey($f)) { continue }   # keep the first (original) backup
    $src = Join-Path $GameDir $f
    if (Test-Path $src) { Copy-Item $src (Join-Path $bk $f) -Force; $manifest[$f] = "existed" } else { $manifest[$f] = "absent" }
}
($manifest.GetEnumerator() | ForEach-Object { "$($_.Key)|$($_.Value)" }) | Set-Content $manifestPath -Encoding ASCII
Say "Backup: $bk" DarkGray

# ---- byte patches -----------------------------------------------------------------------------
foreach ($x in $plan) {
    $d = $fileData[$x[0]]; $o = $x[1]; $n = $x[2]
    [Array]::Copy($n, 0, $d, $o, $n.Length)
}
foreach ($f in ($plan | ForEach-Object { $_[0] } | Select-Object -Unique)) {
    [IO.File]::WriteAllBytes((Join-Path $GameDir $f), $fileData[$f])
    Say "Patched: $f" Green
}
foreach ($x in $inplace) {
    $fs = [IO.File]::Open((Join-Path $GameDir $x[0]), "Open", "ReadWrite")
    try { $fs.Position = $x[1]; $fs.Write($x[2], 0, $x[2].Length) } finally { $fs.Dispose() }
}
foreach ($f in ($inplace | ForEach-Object { $_[0] } | Select-Object -Unique)) { Say "Patched: $f" Green }
# remember the in-place patches, so Uninstall.bat can undo them
$ipPatches = @($patches | Where-Object { $_.inplace })
if ($ipPatches.Count) { ConvertTo-Json -InputObject $ipPatches -Depth 3 | Set-Content (Join-Path $bk "inplace_patches.json") -Encoding ASCII }
if (-not (Test-Path $AimIni)) { Write-AimIni $aimSet }
Say "Enemy aim settings: $AimIni" Green
Show-AimSettings $aimSet

# ---- dgVoodoo2 install --------------------------------------------------------------------------------
Copy-Item (Join-Path $dg "DDraw.dll") $GameDir -Force
Copy-Item (Join-Path $dg "D3DImm.dll") $GameDir -Force
Copy-Item (Join-Path $dg "dgVoodooCpl.exe") $GameDir -Force
$conf = Get-Content (Join-Path $dg "dgVoodoo.conf")
$conf = Set-IniKey $conf "General" "FullScreenMode" "true"
# Always the primary monitor: with "all"/"default" the game can open on a second screen.
$conf = Set-IniKey $conf "General" "Adapters" "1"
$conf = Set-IniKey $conf "General" "FullScreenOutput" "1"
$conf = Set-IniKey $conf "General" "ScalingMode" "centered_ar"
$conf = Set-IniKey $conf "General" "KeepWindowAspectRatio" "true"
$conf = Set-IniKey $conf "GeneralExt" "FPSLimit" ($(if ($VSync -eq 1) { 0 } else { $Fps }))
$conf = Set-IniKey $conf "DirectX" "VideoCard" "internal3D"
$conf = Set-IniKey $conf "DirectX" "VRAM" "1024"
# Filtering and Antialiasing stay "appdriven": forcing them breaks the menus (striped background,
# blank submenus), because LithTech draws them as tiled textures / direct surface writes.
$conf = Set-IniKey $conf "DirectX" "Filtering" "appdriven"
$conf = Set-IniKey $conf "DirectX" "Antialiasing" "appdriven"
$conf = Set-IniKey $conf "DirectX" "AppControlledScreenMode" "false"
$conf = Set-IniKey $conf "DirectX" "DisableAltEnterToToggleScreenMode" "false"
$conf = Set-IniKey $conf "DirectX" "ForceVerticalSync" ($(if ($VSync -eq 1) { "true" } else { "false" }))
$conf = Set-IniKey $conf "DirectX" "dgVoodooWatermark" "false"
Set-Content (Join-Path $GameDir "dgVoodoo.conf") $conf -Encoding ASCII
Say "dgVoodoo2 installed" Green

# ---- autoexec.cfg -----------------------------------------------------------------------------
$ac = Join-Path $GameDir "autoexec.cfg"
$lines = @(); if (Test-Path $ac) { $lines = @(Get-Content $ac) }
$lines = Set-CfgVar $lines "MaxFPS" "0"                 # engine limiter off: dgVoodoo limits precisely
$lines = Set-CfgVar $lines "screenwidth" $mode.W
$lines = Set-CfgVar $lines "screenheight" $mode.H
$lines = Set-CfgVar $lines "RenderDll" "d3d.ren"
# Mouse: InputRate is the minimum window (ms) of the engine's mouse smoothing. The Client.exe patch
# bypasses that smoothing; 1 keeps it minimal anyway if the patch is ever reverted.
$lines = Set-CfgVar $lines "inputrate" "1.000000"
# Raw counts are far denser than the old smoothed input: the lowest menu sensitivity (0 = scale
# 0.00125 rad/count) gives a modern-game feel. Axis names are localized ("##X-axis", "Asse X", ...).
$lines = @($lines | ForEach-Object { if ($_ -match '^scale "##mouse" "([^"]*\b[XY]\b[^"]*)"') { "scale `"##mouse`" `"$($Matches[1])`" 0.001250" } else { $_ } })
$lines = Set-CfgVar $lines "MouseSensitivity" "0.000000"
Set-Content $ac $lines -Encoding ASCII
Say "autoexec.cfg updated (MaxFPS 0, $($mode.W)x$($mode.H))" Green

Say ""
if ($VSync -eq 1) { Say "Done! FPS: V-Sync at $($mode.Hz) Hz." Cyan }
elseif ($Fps -eq 0) { Say "Done! FPS: no limit." Cyan }
else { Say "Done! FPS: limit $Fps." Cyan }
Say "Start the game from Steam as usual. To change the FPS limit, run Install.bat again." Cyan
Say "To make enemies sharper or slower to react, run Aim Settings.bat." Cyan
Say "To go back to the original game, run Uninstall.bat." DarkGray
if (-not $Silent) { Read-Host "Press ENTER to close" | Out-Null }
