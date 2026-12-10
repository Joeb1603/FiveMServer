param([string]$Out, [string]$Game = 'G:\Steam\steamapps\common\Grand Theft Auto V')
# Writes every road path node (x, y, pedOnly) to a CSV: the zone maps' background. Run by fetch.ps1.
$ErrorActionPreference = 'Stop'
$Out = [IO.Path]::GetFullPath($(if ([IO.Path]::IsPathRooted($Out)) { $Out } else { Join-Path (Get-Location).Path $Out }))
$cw = Join-Path (Split-Path -Parent $PSScriptRoot) 'fivem\.codewalker\CodeWalker30_dev48'   # unpacked by gamefile.ps1
Set-Location $cw
[Environment]::CurrentDirectory = $cw
[void][Reflection.Assembly]::LoadFrom((Join-Path $cw 'CodeWalker.Core.dll'))
[CodeWalker.GameFiles.GTA5Keys]::LoadFromPath($Game, $false, $null)
$rpf = New-Object CodeWalker.GameFiles.RpfManager
$rpf.Init($Game, $false, [Action[string]] { param($m) }, [Action[string]] { param($m) }, $false, $false)
$getFile = [CodeWalker.GameFiles.RpfManager].GetMethods() |
    Where-Object { $_.Name -eq 'GetFile' -and $_.GetParameters()[0].ParameterType -eq [string] }
$getYnd = $getFile.MakeGenericMethod([CodeWalker.GameFiles.YndFile])
$paths = $rpf.EntryDict.Keys | Where-Object { $_ -match '\\nodes\d+\.ynd$' -and $_ -notmatch 'mods\\' }
# prefer the update's copy of each file
$byName = @{}
foreach ($p in $paths) { $n = Split-Path -Leaf $p; if (-not $byName.ContainsKey($n) -or $p -like 'update*') { $byName[$n] = $p } }
"ynd files: $($byName.Count)"
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('x,y,ped')
$count = 0
foreach ($p in $byName.Values) {
    $f = $getYnd.Invoke($rpf, [object[]]@([string]$p))
    if (-not $f -or -not $f.Nodes) { continue }
    foreach ($n in $f.Nodes) {
        $ped = if ($n.IsPedNode) { 1 } else { 0 }
        [void]$sb.AppendLine(('{0:0.#},{1:0.#},{2}' -f $n.Position.X, $n.Position.Y, $ped))
        $count++
    }
}
[IO.File]::WriteAllText($Out, $sb.ToString())
"nodes: $count -> $Out"
