#!/bin/sh
# Build the barber shop's C# side (src/BarberShop), copy it into pd_barber and restart the resource.
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT/src/BarberShop"
dotnet msbuild BarberShop.csproj -p:Configuration=Release -v:minimal -nologo | grep -E "error|warning|->" || true
cp bin/Release/BarberShop.net.dll "$ROOT/txData/Qbox_F38BD9.base/resources/[custom]/pd_barber/"
cd "$ROOT" && python tools/fivem/rcon.py "ensure pd_barber" | tail -2
