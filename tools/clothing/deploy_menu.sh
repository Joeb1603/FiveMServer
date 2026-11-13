#!/bin/sh
# Build the clothing shop menu (src/ClothingShop), copy it into pd_clothing and restart the resource.
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT/src/ClothingShop"
dotnet msbuild ClothingShop.csproj -p:Configuration=Release -v:minimal -nologo | grep -E "error|warning|->" || true
cp bin/Release/ClothingShop.net.dll "$ROOT/txData/Qbox_F38BD9.base/resources/[custom]/pd_clothing/"
cd "$ROOT" && python tools/fivem/rcon.py "restart pd_clothing" | tail -2
