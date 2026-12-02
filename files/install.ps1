param(
    [string]$GameDir = "",
    [int]$Fps = -1,          # -1 = ask, 0 = no limit, >0 = limit
    [int]$VSync = -1,        # -1 = ask/auto, 0 = off, 1 = on
    [switch]$Silent
)

$ErrorActionPreference = "Stop"
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$FixName = "Shogo-JDFpsFix"
$BackupDirName = "ShogoFix_Backup"

function Say($msg, $color = "Gray") { Write-Host $msg -ForegroundColor $color }
function Fail($msg) {
    Say ""
    Say "ERRORE: $msg" Red
    if (-not $Silent) { Read-Host "Premi INVIO per chiudere" | Out-Null }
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
    $dlg.Description = "Seleziona la cartella di Shogo (quella con Client.exe)"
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
Say "    dgVoodoo2 + FPS sbloccati con logica a tempo reale" Cyan
Say "  ==============================================" Cyan
Say ""

if (-not (Test-GameDir $GameDir)) { $GameDir = Find-GameDir }
if (-not (Test-GameDir $GameDir)) {
    if ($Silent) { Fail "Cartella del gioco non trovata. Usa -GameDir." }
    Say "Cartella del gioco non trovata automaticamente." Yellow
    $GameDir = Pick-Folder
    if (-not (Test-GameDir $GameDir)) { Fail "La cartella scelta non contiene Shogo (Client.exe, server.dll, SHOGO.REZ)." }
}
Say "Gioco: $GameDir" Green

$running = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -in "Client", "Shogo", "Start" -and $_.Path -and $_.Path.StartsWith($GameDir, [StringComparison]::OrdinalIgnoreCase) }
if ($running) { Fail "Il gioco e' in esecuzione. Chiudilo e riprova." }

# Test write access (Program Files needs admin)
try { $t = Join-Path $GameDir "__shogofix_test.tmp"; [IO.File]::WriteAllText($t, "x"); Remove-Item $t } catch {
    Fail "Non posso scrivere nella cartella del gioco. Avvia Installa.bat come amministratore."
}

# ---- verify every byte patch before touching anything -------------------------------------------
$patches = Get-Content (Join-Path $Here "patches.json") -Raw | ConvertFrom-Json
function HexToBytes($h) { $b = New-Object byte[] ($h.Length / 2); for ($i = 0; $i -lt $b.Length; $i++) { $b[$i] = [Convert]::ToByte($h.Substring($i * 2, 2), 16) }; return , $b }
function BytesEqual($data, $off, $bytes) { for ($i = 0; $i -lt $bytes.Length; $i++) { if ($data[$off + $i] -ne $bytes[$i]) { return $false } }; return $true }

$fileData = @{}
$plan = @()
foreach ($p in $patches) {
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
    if (BytesEqual $d $o $new) { $state = "gia' applicata" }
    elseif (BytesEqual $d $o $orig) { $state = "da applicare"; $plan += , @($p.file, $o, $new) }
    else { Fail ("{0}: versione non riconosciuta (offset 0x{1:X}). Serve Shogo 2.2 (Steam/GOG). Nessun file modificato." -f $p.file, $o) }
    Say ("  [{0}] {1}: {2}" -f $state, $p.file, $p.desc) DarkGray
}

# ---- FPS choice -------------------------------------------------------------------------------
$mode = Get-DesktopMode
if ($Fps -lt 0) {
    $rec = [Math]::Max(30, $mode.Hz - 3)
    if ($Silent) { $Fps = $rec; if ($VSync -lt 0) { $VSync = 0 } }
    else {
        Say ""
        Say "Il tuo schermo: $($mode.W)x$($mode.H) a $($mode.Hz) Hz" White
        Say "Limite FPS (la logica di gioco e le cutscene restano a velocita' corretta con qualsiasi scelta):" White
        Say "  1) $rec FPS  (consigliato: mouse reattivo come nei giochi moderni, ideale con G-Sync/FreeSync)"
        Say "  2) V-Sync a $($mode.Hz) Hz  (monitor senza G-Sync/FreeSync: niente tearing, ma mouse meno reattivo)"
        Say "  3) 144 FPS"
        Say "  4) 240 FPS"
        Say "  5) Nessun limite"
        Say "  6) Valore personalizzato"
        $c = Read-Host "Scelta [1]"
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
    Say "Scarico dgVoodoo2 2.87.6 dal sito ufficiale (GitHub dege-diosg)..." Cyan
    $zip = Join-Path $env:TEMP "dgVoodoo2_87_6.zip"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = "SilentlyContinue"
        Invoke-WebRequest -Uri $DgUrl -OutFile $zip -UseBasicParsing
    } catch { Fail "download di dgVoodoo2 non riuscito ($($_.Exception.Message)). Scaricalo a mano da $DgUrl e mettilo in $zip, poi riprova." }
    if ((Get-FileHash $zip -Algorithm SHA256).Hash.ToLower() -ne $DgSha) { Remove-Item $zip -Force; Fail "il file di dgVoodoo2 scaricato non corrisponde a quello atteso." }
    try { New-Item -ItemType Directory -Force $dg | Out-Null; [IO.File]::WriteAllText((Join-Path $dg ".w"), "") ; Remove-Item (Join-Path $dg ".w") }
    catch { $dg = Join-Path $env:TEMP "dgVoodoo2_87_6"; New-Item -ItemType Directory -Force $dg | Out-Null }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $za = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        foreach ($k in $DgFiles.Keys) {
            $e = $za.Entries | Where-Object { $_.FullName -replace '\\', '/' -eq $k } | Select-Object -First 1
            if (-not $e) { Fail "dgVoodoo2: $k non trovato nell'archivio." }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($e, (Join-Path $dg $DgFiles[$k]), $true)
        }
    } finally { $za.Dispose() }
    Say "dgVoodoo2 scaricato e verificato" DarkGray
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
Say "Backup in: $bk" DarkGray

# ---- byte patches -----------------------------------------------------------------------------
foreach ($x in $plan) {
    $d = $fileData[$x[0]]; $o = $x[1]; $n = $x[2]
    [Array]::Copy($n, 0, $d, $o, $n.Length)
}
foreach ($f in ($plan | ForEach-Object { $_[0] } | Select-Object -Unique)) {
    [IO.File]::WriteAllBytes((Join-Path $GameDir $f), $fileData[$f])
    Say "Patchato: $f" Green
}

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
Say "dgVoodoo2 installato" Green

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
Say "autoexec.cfg aggiornato (MaxFPS 0, $($mode.W)x$($mode.H))" Green

Say ""
if ($VSync -eq 1) { Say "Fatto! FPS: V-Sync a $($mode.Hz) Hz." Cyan }
elseif ($Fps -eq 0) { Say "Fatto! FPS: nessun limite." Cyan }
else { Say "Fatto! FPS: limite $Fps." Cyan }
Say "Avvia il gioco normalmente da Steam. Per cambiare il limite FPS riesegui Installa.bat." Cyan
Say "Per tornare all'originale esegui Disinstalla.bat." DarkGray
if (-not $Silent) { Read-Host "Premi INVIO per chiudere" | Out-Null }
