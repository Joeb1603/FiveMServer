#!/bin/sh
# Build the property menus' C# side (src/PropertyMenu), copy it into pd_property and restart the resource.
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT/src/PropertyMenu"
dotnet msbuild PropertyMenu.csproj -p:Configuration=Release -v:minimal -nologo | grep -E "error|warning|->" || true
cp bin/Release/PropertyMenu.net.dll "$ROOT/txData/Qbox_F38BD9.base/resources/[custom]/pd_property/"
cp "$ROOT/src/CharacterCreator/CharacterCreator/NativeUI.dll" "$ROOT/txData/Qbox_F38BD9.base/resources/[custom]/pd_property/"
cd "$ROOT" && python tools/fivem/rcon.py "ensure pd_property" | tail -2
