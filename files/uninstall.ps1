param([string]$GameDir = "", [switch]$Silent)
$ErrorActionPreference = "Stop"
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path

function Say($m, $c = "Gray") { Write-Host $m -ForegroundColor $c }
function Fail($m) { Say "ERROR: $m" Red; if (-not $Silent) { Read-Host "Press ENTER to close" | Out-Null }; exit 1 }
function Test-GameDir($d) { return ($d -and (Test-Path (Join-Path $d "Client.exe")) -and (Test-Path (Join-Path $d "ShogoFix_Backup\manifest.txt"))) }

if (-not (Test-GameDir $GameDir)) {
    $cands = @((Split-Path -Parent $Here), (Split-Path -Parent (Split-Path -Parent $Here)))
    foreach ($k in "HKLM:\SOFTWARE\WOW6432Node\Monolith Productions\Shogo\1.0", "HKLM:\SOFTWARE\Monolith Productions\Shogo\1.0") {
        try { $cands += (Get-ItemProperty $k -ErrorAction Stop).Install_Path } catch {}
    }
    foreach ($c in $cands) { if (Test-GameDir $c) { $GameDir = $c; break } }
}
if (-not (Test-GameDir $GameDir)) {
    if ($Silent) { Fail "Fix installation not found." }
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Select the Shogo folder"
    if ($dlg.ShowDialog() -eq "OK") { $GameDir = $dlg.SelectedPath }
    if (-not (Test-GameDir $GameDir)) { Fail "The fix is not installed in this folder." }
}

$bk = Join-Path $GameDir "ShogoFix_Backup"
# patches written in place into the big .REZ archives: put the original bytes back
$ip = Join-Path $bk "inplace_patches.json"
if (Test-Path $ip) {
    function HexToBytes($h) { $b = New-Object byte[] ($h.Length / 2); for ($i = 0; $i -lt $b.Length; $i++) { $b[$i] = [Convert]::ToByte($h.Substring($i * 2, 2), 16) }; return , $b }
    $restored = @{}
    $ipList = Get-Content $ip -Raw | ConvertFrom-Json
    # the aim tables ("tune") last, and only in files whose fix code was put back
    foreach ($p in @($ipList | Sort-Object { [bool]$_.tune })) {
        $path = Join-Path $GameDir $p.file
        if (-not (Test-Path $path)) { continue }
        $orig = HexToBytes $p.orig; $new = HexToBytes $p.new
        $fs = [IO.File]::Open($path, "Open", "ReadWrite")
        try {
            $cur = New-Object byte[] $new.Length; $fs.Position = [long]$p.offset; [void]$fs.Read($cur, 0, $cur.Length)
            if (([Convert]::ToBase64String($cur) -eq [Convert]::ToBase64String($new)) -or ($p.tune -and $restored[$p.file])) {
                $fs.Position = [long]$p.offset; $fs.Write($orig, 0, $orig.Length); $restored[$p.file] = 1
            }
        } finally { $fs.Dispose() }
    }
    foreach ($f in $restored.Keys) { Say "Restored: $f" Green }
}
$ai = Join-Path $GameDir "ShogoFix_Aim.ini"
if (Test-Path $ai) { Remove-Item $ai -Force; Say "Removed: ShogoFix_Aim.ini" Green }
function Restore-Autoexec($cur, $orig) {
    # Put back only the settings the installer changed. Everything else in autoexec.cfg (key bindings,
    # options changed in the game menus) is kept as it is now.
    $o = @(Get-Content $orig); $c = @(Get-Content $cur)
    foreach ($k in "MaxFPS", "screenwidth", "screenheight", "RenderDll", "InputRate", "MouseSensitivity") {
        $pat = '^\s*"' + $k + '"\s'
        $ol = @($o | Where-Object { $_ -match $pat }) | Select-Object -First 1
        if ($ol) {
            $hit = $false
            $c = @($c | ForEach-Object { if ($_ -match $pat) { if (-not $hit) { $hit = $true; $ol } } else { $_ } })
            if (-not $hit) { $c += $ol }
        } else { $c = @($c | Where-Object { $_ -notmatch $pat }) }
    }
    $c = @($c | ForEach-Object {
        if ($_ -match '^scale "##mouse" "([^"]+)"') {
            $axis = $Matches[1]; $ol = @($o | Where-Object { $_.StartsWith('scale "##mouse" "' + $axis + '"') }) | Select-Object -First 1
            if ($ol) { $ol } else { $_ }
        } else { $_ }
    })
    Set-Content $cur $c -Encoding ASCII
}
foreach ($l in Get-Content (Join-Path $bk "manifest.txt")) {
    $f, $state = $l.Split("|")
    $dst = Join-Path $GameDir $f
    if ($f -eq "autoexec.cfg" -and $state -eq "existed" -and (Test-Path $dst)) {
        Restore-Autoexec $dst (Join-Path $bk $f); Say "Restored: autoexec.cfg settings (your key bindings are kept)" Green
    }
    elseif ($state -eq "existed") { Copy-Item (Join-Path $bk $f) $dst -Force; Say "Restored: $f" Green }
    elseif (Test-Path $dst) { Remove-Item $dst -Force; Say "Removed: $f" Green }
}
Remove-Item $bk -Recurse -Force
Say "The game is back to its original state." Cyan
if (-not $Silent) { Read-Host "Press ENTER to close" | Out-Null }
