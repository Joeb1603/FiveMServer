param([string]$Game = 'G:\Steam\steamapps\common\Grand Theft Auto V')
# Pulls what the stash house tools read into tools/stash/raw (gitignored), from the Legacy install FiveM runs:
# the 25 placement files (plain JSON), the shipped script (.ysc, for yscstrings.py) and the list of every file
# in the game (names for decode.py to try against the placement files' model hashes).
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/stash/fetch.ps1
$ErrorActionPreference = 'Stop'
$raw = Join-Path $PSScriptRoot 'raw'
$tool = Join-Path (Split-Path -Parent $PSScriptRoot) 'fivem\gamefile.ps1'
New-Item -ItemType Directory -Force $raw | Out-Null
$all = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tool -Game $Game -Find '.'
$all | Out-File -Encoding utf8 (Join-Path $raw 'gamefiles.txt')
$want = $all | Where-Object { $_ -match '(?i)daily_stash_house_\d+_00\.ugc$|fm_content_stash_house\.ysc$' }
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tool -Game $Game -Extract ($want -join ',') -Out $raw |
    Select-String 'not found'
"done: $raw ($($want.Count) files)"
