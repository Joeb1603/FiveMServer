# CharacterCreator (C# / NativeUI, `src/CharacterCreator`)

- **Build:** `dotnet msbuild CharacterCreator.csproj -p:Configuration=Release` (in `src/CharacterCreator/CharacterCreator`). The NuGet `packages/` folder (CitizenFX.Core.Client) is committed, so no restore is needed. All the code is in `Main.cs`.
- **Deploy:** copy `bin/Release/CharacterCreator.net.dll` to `[custom]/CharacterCreator/`. `NativeUI.dll` and `stream/NativeUI.ytd` are already there.
- **Menus:** Sex, Name (ox_lib popup via pd_core), Heritage (mom/dad list + resemblance/skin sliders), Features (grid and line panels with style presets), Appearance (hair + colour/highlight pickers, overlays with opacity + colour panels, eye colour), Apparel (three preset outfits per sex; every piece is a free starter item in `pd_clothing`, and a top's arms and under-layer must be the ones the shop catalogue gives it, see `STARTER_ITEMS` in `tools/clothing/rules.py`), Save & Continue.
- **Applying changes:** each part (heritage, features, hair, overlays, eyes, apparel) is applied only when its own state changes, so the head doesn't flicker.
- **NativeUI panel quirks** (found by disassembling `NativeUI.dll`; don't "simplify" this away):
  - Grid and line panels only align the circle with the grid on their first draw. After the panel moves, `CirclePosition` reads junk.
  - `UIMenuPercentagePanel.Percentage` is computed from the **current mouse X**, not a stored value.
  - `UIMenuColorPanel.CurrentSelection` is a real stored value and safe to read.
  - So the creator keeps its own values, reads a panel only while its private `Pressed` field is true (via reflection), and pushes the stored values back into the panels every frame (`SyncPanels`).
- Keep the descriptions of panel items very short (`"Grid"`, `"Slider"`, `"Hair"`). Long ones wrap and overlap the panel.
- The face-feature directions were checked against GTA's `SetPedFaceFeature` conventions (the first-named extreme is -1).
- **From the code review of 2026-12-22:** each player is in a routing bucket of their own while in the creator (`pd_core:server:creator`, 30000 + server id). The latest change of sex wins (`modelLoads`). The board's scaleform movie is asked for once and let go only when the creator closes: the game doesn't count requests. Eye make-up is stored by the game's own number (`OverlayControl.Styles`: 16-31 and 33 are face paints). Facial hair stays off for women (the barber couldn't take it off). The screen fades in once the character stands at the door, and out before the camera and board go. A finished event sent by hand (`CharacterCreator:finished`) doesn't close the menu: end a test with the real Save & Continue.
