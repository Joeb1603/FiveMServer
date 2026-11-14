#!/bin/sh
# Build the gun shop's C# side (src/GunShop), copy it into pd_guns and restart the resource.
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT/src/GunShop"
dotnet msbuild GunShop.csproj -p:Configuration=Release -v:minimal -nologo | grep -E "error|warning|->" || true
cp bin/Release/GunShop.net.dll "$ROOT/txData/Qbox_F38BD9.base/resources/[custom]/pd_guns/"
cd "$ROOT" && python tools/fivem/rcon.py "ensure pd_guns" | tail -2
