#!/bin/sh
# Build the car mod shop's C# side (src/CarModShop), copy it into pd_carmod and restart the resource.
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT/src/CarModShop"
dotnet msbuild CarModShop.csproj -p:Configuration=Release -v:minimal -nologo | grep -E "error|warning|->" || true
DEST="$ROOT/txData/Qbox_F38BD9.base/resources/[custom]/pd_carmod"
cp bin/Release/CarModShop.net.dll "$DEST/"
[ -f "$DEST/NativeUI.dll" ] || cp "$ROOT/src/CharacterCreator/CharacterCreator/NativeUI.dll" "$DEST/"
cd "$ROOT" && python tools/fivem/rcon.py "ensure pd_carmod" | tail -3
