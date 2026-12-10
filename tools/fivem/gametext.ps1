param(
    [Parameter(Mandatory = $true)][string[]]$Labels,
    [string]$Game = 'H:\SteamLibrary\steamapps\common\Grand Theft Auto V Enhanced',
    [switch]$Legacy,
    [string]$Lang = 'american'
)
# Finds text labels in a GTA V install's .gxt2 files (every language folder matching -Lang), through CodeWalker's
# library: prints label | file | text. Enhanced by default (it has gen9-only text that build 3889 lacks); -Legacy
# with -Game pointing at the Legacy install. Run with Windows PowerShell 5.1 (CodeWalker is .NET Framework):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/fivem/gametext.ps1 -Labels TXS_IB_SKIP,TXM_HURY
# CodeWalker 30_dev48 (Joe's copy from CodeWalker's Discord, stuff-for-claude/CodeWalker30_dev48.zip) is unpacked
# into tools/fivem/.codewalker/ (gitignored) on first use. Reading the keys and every archive's index takes ~10 s.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$cw = Join-Path $PSScriptRoot '.codewalker\CodeWalker30_dev48'
if (-not (Test-Path -LiteralPath (Join-Path $cw 'CodeWalker.Core.dll'))) {
    $zip = Join-Path $root 'stuff-for-claude\CodeWalker30_dev48.zip'
    if (-not (Test-Path -LiteralPath $zip)) { throw "CodeWalker not found: put CodeWalker30_dev48.zip in stuff-for-claude" }
    Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $PSScriptRoot '.codewalker') -Force
}
Set-Location $cw
[Environment]::CurrentDirectory = $cw
[void][Reflection.Assembly]::LoadFrom((Join-Path $cw 'CodeWalker.Core.dll'))

$gen9 = -not $Legacy
$want = @{}
$Labels = $Labels | ForEach-Object { $_ -split ',' } | Where-Object { $_ }   # -File passes 'A,B' as one string
foreach ($l in $Labels) { $want[[CodeWalker.GameFiles.JenkHash]::GenHash($l.ToLower())] = $l }

[CodeWalker.GameFiles.GTA5Keys]::LoadFromPath($Game, $gen9, $null)
$errors = New-Object System.Collections.Generic.List[string]
$rpf = New-Object CodeWalker.GameFiles.RpfManager
$rpf.Init($Game, $gen9, [Action[string]] { param($m) }, [Action[string]] { param($m) $errors.Add($m) }, $false, $false)
if ($errors.Count) { "archive errors: $($errors.Count)"; $errors | Select-Object -First 5 }

$getFile = [CodeWalker.GameFiles.RpfManager].GetMethods() |
    Where-Object { $_.Name -eq 'GetFile' -and $_.GetParameters()[0].ParameterType -eq [string] }
$getGxt = $getFile.MakeGenericMethod([CodeWalker.GameFiles.Gxt2File])
$found = 0
foreach ($p in ($rpf.EntryDict.Keys | Where-Object { $_ -like '*.gxt2' -and $_ -match $Lang })) {
    try { $f = $getGxt.Invoke($rpf, [object[]]@([string]$p)) } catch { continue }
    if (-not $f -or -not $f.TextEntries) { continue }
    foreach ($e in $f.TextEntries) {
        if ($want.ContainsKey($e.Hash)) { $found++; '{0} | {1} | {2}' -f $want[$e.Hash], $p, $e.Text }
    }
}
"matches: $found"
