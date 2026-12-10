param(
    [string]$Find,                 # list files whose archive path matches this regex
    [string[]]$Extract,            # archive paths to write out (as listed by -Find)
    [string]$Out = '.',            # folder to write extracted files into
    [string]$Game = 'G:\Steam\steamapps\common\Grand Theft Auto V',
    [switch]$Enhanced,             # Enhanced instead of Legacy (-Game defaults to its folder then)
    [switch]$Xml                   # also write binary meta / resources (.ymt, .ymap, .ynd...) as CodeWalker's XML
)
# Lists or extracts files from a GTA V install's archives through CodeWalker's library (see gametext.ps1).
# Legacy by default (the game FiveM runs). Run with Windows PowerShell 5.1:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/fivem/gamefile.ps1 -Find 'popzone'
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/fivem/gamefile.ps1 -Extract 'common.rpf\data\levels\gta5\popzone.ipl' -Out tools/x/raw
# Extracted files keep their name (GetFileData: resources keep their RSC7 header); -Xml adds a .xml beside each.
$ErrorActionPreference = 'Stop'
if ($Enhanced -and -not $PSBoundParameters.ContainsKey('Game')) { $Game = 'H:\SteamLibrary\steamapps\common\Grand Theft Auto V Enhanced' }
if (-not [IO.Path]::IsPathRooted($Out)) { $Out = Join-Path (Get-Location).Path $Out }
$Out = [IO.Path]::GetFullPath($Out)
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
$gen9 = [bool]$Enhanced
[CodeWalker.GameFiles.GTA5Keys]::LoadFromPath($Game, $gen9, $null)
$rpf = New-Object CodeWalker.GameFiles.RpfManager
$rpf.Init($Game, $gen9, [Action[string]] { param($m) }, [Action[string]] { param($m) }, $false, $false)

if ($Find) {
    $rpf.EntryDict.Keys | Where-Object { $_ -match $Find } | Sort-Object
}
$Extract = $Extract | ForEach-Object { $_ -split ',' } | Where-Object { $_ }   # -File passes 'A,B' as one string
if ($Extract) {
    New-Item -ItemType Directory -Force $Out | Out-Null
    foreach ($p in $Extract) {
        $data = $rpf.GetFileData([string]$p)
        if (-not $data) { "not found: $p"; continue }
        $dst = Join-Path $Out (Split-Path -Leaf $p)
        [IO.File]::WriteAllBytes($dst, $data)
        "{0} -> {1} ({2} bytes)" -f $p, $dst, $data.Length
        if ($Xml) {
            $name = ''
            $x = [CodeWalker.GameFiles.MetaXml]::GetXml([CodeWalker.GameFiles.RpfFileEntry]$rpf.GetEntry([string]$p), $data, [ref]$name, $Out)
            if ($x) { $xp = Join-Path $Out ((Split-Path -Leaf $p) + '.xml'); [IO.File]::WriteAllText($xp, $x); "  xml -> $xp" } else { '  no xml for this type' }
        }
    }
}
