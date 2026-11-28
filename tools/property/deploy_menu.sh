#!/bin/sh
# Build the script menus' C# side (src/PropertyMenu), copy it into every resource that runs it (pd_property,
# pd_interaction, pd_heist) and restart them.
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT/src/PropertyMenu"
dotnet msbuild PropertyMenu.csproj -p:Configuration=Release -v:minimal -nologo | grep -E "error|warning|->" || true
for r in pd_property pd_interaction pd_heist; do
    cp bin/Release/PropertyMenu.net.dll "$ROOT/txData/Qbox_F38BD9.base/resources/[custom]/$r/"
    cp "$ROOT/src/CharacterCreator/CharacterCreator/NativeUI.dll" "$ROOT/txData/Qbox_F38BD9.base/resources/[custom]/$r/"
done
cd "$ROOT"
for r in pd_property pd_interaction pd_heist; do python tools/fivem/rcon.py "ensure $r" | tail -2; done
