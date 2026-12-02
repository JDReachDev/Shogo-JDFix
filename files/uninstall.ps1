param([string]$GameDir = "", [switch]$Silent)
$ErrorActionPreference = "Stop"
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path

function Say($m, $c = "Gray") { Write-Host $m -ForegroundColor $c }
function Fail($m) { Say "ERRORE: $m" Red; if (-not $Silent) { Read-Host "Premi INVIO per chiudere" | Out-Null }; exit 1 }
function Test-GameDir($d) { return ($d -and (Test-Path (Join-Path $d "Client.exe")) -and (Test-Path (Join-Path $d "ShogoFix_Backup\manifest.txt"))) }

if (-not (Test-GameDir $GameDir)) {
    $cands = @((Split-Path -Parent $Here), (Split-Path -Parent (Split-Path -Parent $Here)))
    foreach ($k in "HKLM:\SOFTWARE\WOW6432Node\Monolith Productions\Shogo\1.0", "HKLM:\SOFTWARE\Monolith Productions\Shogo\1.0") {
        try { $cands += (Get-ItemProperty $k -ErrorAction Stop).Install_Path } catch {}
    }
    foreach ($c in $cands) { if (Test-GameDir $c) { $GameDir = $c; break } }
}
if (-not (Test-GameDir $GameDir)) {
    if ($Silent) { Fail "Installazione della patch non trovata." }
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Seleziona la cartella di Shogo"
    if ($dlg.ShowDialog() -eq "OK") { $GameDir = $dlg.SelectedPath }
    if (-not (Test-GameDir $GameDir)) { Fail "In questa cartella la patch non risulta installata." }
}

$bk = Join-Path $GameDir "ShogoFix_Backup"
foreach ($l in Get-Content (Join-Path $bk "manifest.txt")) {
    $f, $state = $l.Split("|")
    $dst = Join-Path $GameDir $f
    if ($state -eq "existed") { Copy-Item (Join-Path $bk $f) $dst -Force; Say "Ripristinato: $f" Green }
    elseif (Test-Path $dst) { Remove-Item $dst -Force; Say "Rimosso: $f" Green }
}
Remove-Item $bk -Recurse -Force
Say "Gioco riportato allo stato originale." Cyan
if (-not $Silent) { Read-Host "Premi INVIO per chiudere" | Out-Null }
