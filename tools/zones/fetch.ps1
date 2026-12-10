param([string]$Game = 'G:\Steam\steamapps\common\Grand Theft Auto V')
# Pulls the game files the zone tools read into tools/zones/raw (gitignored), from the Legacy install FiveM runs.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/zones/fetch.ps1
# Then: python tools/zones/ganggroups.py; gangs.py; gangpoints.py; render.py; render_gangs.py (see CLAUDE.md here).
$ErrorActionPreference = 'Stop'
$raw = Join-Path $PSScriptRoot 'raw'
$tool = Join-Path (Split-Path -Parent $PSScriptRoot) 'fivem\gamefile.ps1'
function Get-GameFile([string[]]$paths, [string]$out, [switch]$xml) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $tool, '-Game', $Game, '-Extract', ($paths -join ','), '-Out', $out)
    if ($xml) { $a += '-Xml' }
    & powershell.exe @a | Select-String 'not found|no xml'
}
# zone boxes, zone settings (scumminess, police, schedules), the population schedules and groups, ped model sets,
# scenario type names
Get-GameFile @('update\update.rpf\common\data\levels\gta5\popzone.ipl', 'common.rpf\data\levels\gta5\mapzones.xml',
              'update\update.rpf\common\data\levels\gta5\popcycle.dat',
              'update\update.rpf\common\data\ai\ambientpedmodelsets.meta',
              'update\update.rpf\common\data\ai\scenarios.meta') $raw
Get-GameFile @('update\update.rpf\x64\levels\gta5\zonebind.ymt', 'update\update.rpf\x64\levels\gta5\popgroups.ymt') $raw -xml
# every hand-placed scenario point file, as XML
$scen = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tool -Game $Game -Find '\\levels\\gta5\\scenario\\.*\.ymt$' |
    Where-Object { $_ -like 'update*' }
Get-GameFile $scen (Join-Path $raw 'scen') -xml
Get-ChildItem (Join-Path $raw 'scen') -Filter *.ymt | Remove-Item
# the road network (path nodes) for the maps' background
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'roads.ps1') -Out (Join-Path $raw 'roads.csv') -Game $Game
# the zones' display names (popzone.ipl's 8th column is the text label)
$labels = Get-Content (Join-Path $raw 'popzone.ipl') | Where-Object { ($_ -split ',').Count -ge 9 } |
    ForEach-Object { ($_ -split ',')[7].Trim().ToUpper() } | Sort-Object -Unique
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path (Split-Path -Parent $PSScriptRoot) 'fivem\gametext.ps1') -Legacy -Game $Game -Labels ($labels -join ',') |
    Out-File -Encoding utf8 (Join-Path $raw 'names.txt')
"done: $raw"
