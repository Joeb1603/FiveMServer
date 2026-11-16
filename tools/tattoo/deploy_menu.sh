#!/bin/sh
# Build the tattoo parlour's C# side (src/TattooShop), copy it into pd_tattoo and restart the resource.
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT/src/TattooShop"
dotnet msbuild TattooShop.csproj -p:Configuration=Release -v:minimal -nologo | grep -E "error|warning|->" || true
cp bin/Release/TattooShop.net.dll "$ROOT/txData/Qbox_F38BD9.base/resources/[custom]/pd_tattoo/"
cd "$ROOT" && python tools/fivem/rcon.py "ensure pd_tattoo" | tail -2
