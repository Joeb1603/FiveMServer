using CitizenFX.Core;
using CitizenFX.Core.Native;
using CitizenFX.Core.UI;
using NativeUI;
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Threading.Tasks;
using static CitizenFX.Core.Native.API;

namespace CharacterCreator
{
    public class Main : BaseScript
    {
        public static UIMenu MainMenu { get; private set; }
        public static MenuPool MenuPool { get; private set; }

        private bool firstTick = true;
        private bool male = true;
        private int index;
        private int signObject1;
        private int signObject2;
        private int signProp1;
        private int signProp2;
        private bool removeItems = false;
        private bool introPlaying = false;
        private bool menuOpen = false;
        bool readyToClose = false;

        // Character details (sent to pd_core on Save & Continue)
        private string firstName = "";
        private string lastName = "";
        private string boardName = "New Character";
        private bool finished = false;
        private bool typing = false;
        private int boardGeneration = 0;
        private int boardMovie = 0;          // the board's text: asked for once, let go when the creator closes
        private int modelLoads = 0;          // the latest change of sex wins, however long an earlier model takes

        // Menu items that drive the ped (polled by ApplyTick, NativeUI panels have no change events)
        private UIMenuListItem sexItem;
        private UIMenuItem nameItem, finishItem;
        private UIMenuListItem itemMothers, itemFathers;
        private UIMenuSliderHeritageItem resemblance, skinTone;
        private UIMenuListItem hairTypes, eyeColorTypes, apparelStyle;
        private UIMenuColorPanel hairColour, hairHighlight;
        private readonly List<FeatureControl> features = new List<FeatureControl>();
        private readonly List<OverlayControl> overlays = new List<OverlayControl>();
        private readonly Dictionary<UIMenu, int> menuCameraIndex = new Dictionary<UIMenu, int>();
        private List<dynamic> maleHair, femaleHair;

        // Last applied state per part, so changing one slider only re-applies that part (no head flicker).
        private readonly Dictionary<string, string> lastApplied = new Dictionary<string, string>();
        private int lastApplyTime = 0;

        #region Control descriptors
        // NativeUI panel quirks (found by disassembling NativeUI.dll):
        //  - Grid/line panels only line the circle up with the grid on the first draw; when the panel moves
        //    on screen the circle stays put, so CirclePosition reads junk.
        //  - UIMenuPercentagePanel.Percentage is computed from the *current mouse X*, not a stored value.
        //  - UIMenuColorPanel.CurrentSelection is a real stored index (safe to read any time).
        // So we keep our own values, read a panel only while it is being dragged (its private "Pressed"
        // flag), and push our values back into the panels every frame so they draw in the right place.
        private class FeatureControl
        {
            public UIMenuListItem List;
            public UIMenuGridPanel Grid;
            public UIMenuHorizontalOneLineGridPanel Line;
            public int XFeature = -1;
            public int YFeature = -1;
            public bool InvertX;
            public bool InvertY;
            public PointF[] Presets;
            public PointF Value = new PointF(0.5f, 0.5f); // 0..1, 0.5 = neutral
            public int LastIndex;
        }

        private class OverlayControl
        {
            public UIMenuListItem List;          // style, index 0 = none
            public UIMenuPercentagePanel Opacity;
            public UIMenuColorPanel Colour;      // optional
            public int OverlayId;
            public int ColourType; // 1 = hair-type colours, 2 = makeup colours
            public float OpacityValue = 1f;
            public int[] Styles;                 // the game's number of each style after the first (null: 0, 1, 2...)
            public bool MenOnly;
        }

        private static bool IsPanelPressed(object panel)
        {
            try
            {
                var field = panel.GetType().GetField("Pressed", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance);
                if (field != null) return (bool)field.GetValue(panel);
            }
            catch { }
            return IsDisabledControlPressed(0, 24); // fallback: left mouse held
        }

        private static float Clamp01(float v) => Math.Max(0f, Math.Min(1f, v));
        #endregion

        #region Apparel presets
        // Starting-point outfits: (component, drawable, texture).
        // Every piece is a free starter item in pd_clothing (tools/clothing/rules.py STARTER_ITEMS), and a top's
        // arms (3) and under-layer (8) are the ones the shop catalogue gives it: change them together.
        // Components: 3 = arms/torso, 4 = legs, 6 = shoes, 8 = undershirt, 11 = top.
        private static readonly int[][][] MaleOutfits =
        {
            new[] { new[] { 3, 0, 0 }, new[] { 4, 1, 0 }, new[] { 6, 1, 0 }, new[] { 8, 15, 0 }, new[] { 11, 0, 0 } },   // Street
            new[] { new[] { 3, 4, 0 }, new[] { 4, 10, 0 }, new[] { 6, 10, 0 }, new[] { 8, 10, 0 }, new[] { 11, 4, 0 } },  // Formal: sports coat over the white shirt
            new[] { new[] { 3, 0, 0 }, new[] { 4, 0, 0 }, new[] { 6, 1, 0 }, new[] { 8, 15, 0 }, new[] { 11, 1, 0 } },    // Casual
        };
        private static readonly int[][][] FemaleOutfits =
        {
            new[] { new[] { 3, 9, 0 }, new[] { 4, 0, 0 }, new[] { 6, 1, 0 }, new[] { 8, 3, 0 }, new[] { 11, 9, 0 } },     // Street
            new[] { new[] { 3, 5, 0 }, new[] { 4, 6, 0 }, new[] { 6, 0, 0 }, new[] { 8, 0, 0 }, new[] { 11, 6, 0 } },     // Formal: tux jacket over the white T-shirt
            new[] { new[] { 3, 0, 0 }, new[] { 4, 1, 0 }, new[] { 6, 3, 0 }, new[] { 8, 3, 0 }, new[] { 11, 0, 0 } },     // Casual
        };
        #endregion

        #region Camera handling

        #region Camera Offsets
        internal static List<KeyValuePair<Vector3, Vector3>> CameraOffsets { get; } = new List<KeyValuePair<Vector3, Vector3>>()
        {
            //Zoom - lower = closer
            //Rotation - lower = facing upwards

            // Full body
            new KeyValuePair<Vector3, Vector3>(new Vector3(0f, 2.8f, 0.3f), new Vector3(0f, 0f, 0f)),

            // Head level
            new KeyValuePair<Vector3, Vector3>(new Vector3(0f, 0.9f, 0.65f), new Vector3(0f, 0.5f, 0.6f)),

            // Upper Body
            new KeyValuePair<Vector3, Vector3>(new Vector3(0f, 1.4f, 0.5f), new Vector3(0f, 0f, 0.3f)),

            // Lower Body
            new KeyValuePair<Vector3, Vector3>(new Vector3(0f, 1.6f, -0.3f), new Vector3(0f, 0f, -0.45f)),

            // Shoes
            new KeyValuePair<Vector3, Vector3>(new Vector3(0f, 0.98f, -0.7f), new Vector3(0f, 0f, -0.90f)),

            // Lower Arms
            new KeyValuePair<Vector3, Vector3>(new Vector3(0f, 0.98f, 0.1f), new Vector3(0f, 0f, 0f)),

            // Full arms
            new KeyValuePair<Vector3, Vector3>(new Vector3(0f, 1.3f, 0.35f), new Vector3(0f, 0f, 0.15f)),
        };
        #endregion

        internal static bool reverseCamera = false;

        private static Camera camera;
        internal static float CameraFov { get; set; } = 45;
        internal static int CurrentCam { get; set; }

        private async Task UpdateCamera(Camera oldCamera, Vector3 pos, Vector3 pointAt, int duration)
        {
            var newCam = CreateCam("DEFAULT_SCRIPTED_CAMERA", true);
            var newCamera = new Camera(newCam)
            {
                Position = pos,
                FieldOfView = CameraFov
            };

            newCamera.PointAt(pointAt);
            oldCamera.InterpTo(newCamera, duration, true, true);
            while (oldCamera.IsInterpolating || !newCamera.IsActive)
            {
                if (!introPlaying)
                {
                    SetEntityCollision(Game.PlayerPed.Handle, false, false);
                    Game.PlayerPed.IsPositionFrozen = true;
                    await Delay(0);
                }
                else
                {
                    SetEntityCollision(Game.PlayerPed.Handle, true, true);
                    Game.PlayerPed.IsPositionFrozen = false;
                    await Delay(0);
                }
            }
            await Delay(50);
            oldCamera.Delete();
            CurrentCam = newCam;
            camera = newCamera;
        }
        #endregion

        public Main()
        {
            EventHandlers["OpenCharacterCreator"] += new Action(OpenMenu);
            EventHandlers["CharacterCreator:setName"] += new Action<dynamic, dynamic>(OnNameEntered);

            Tick += ControlsTick;
            Tick += CameraManagerTick;
            Tick += OnTick;
            Tick += HideMinimap;
            Tick += ApplyTick;
        }

        private async Task HideMinimap()
        {
            if (menuOpen)
            {
                HideHudAndRadarThisFrame();
            }
            await Task.FromResult(0);
        }

        /// <summary>Every frame while the creator is up. A tick of its own: the camera's waits a second for each of its
        /// moves, and the keys worked again meanwhile.</summary>
        private async Task ControlsTick()
        {
            if (menuOpen)
            {
                Game.DisableControlThisFrame(0, Control.MoveDown);
                Game.DisableControlThisFrame(0, Control.MoveDownOnly);
                Game.DisableControlThisFrame(0, Control.MoveLeft);
                Game.DisableControlThisFrame(0, Control.MoveLeftOnly);
                Game.DisableControlThisFrame(0, Control.MoveLeftRight);
                Game.DisableControlThisFrame(0, Control.MoveRight);
                Game.DisableControlThisFrame(0, Control.MoveRightOnly);
                Game.DisableControlThisFrame(0, Control.MoveUp);
                Game.DisableControlThisFrame(0, Control.MoveUpDown);
                Game.DisableControlThisFrame(0, Control.MoveUpOnly);
                Game.DisableControlThisFrame(0, Control.NextCamera);
                Game.DisableControlThisFrame(0, Control.LookBehind);
                Game.DisableControlThisFrame(0, Control.LookDown);
                Game.DisableControlThisFrame(0, Control.LookDownOnly);
                Game.DisableControlThisFrame(0, Control.LookLeft);
                Game.DisableControlThisFrame(0, Control.LookLeftOnly);
                Game.DisableControlThisFrame(0, Control.LookLeftRight);
                Game.DisableControlThisFrame(0, Control.LookRight);
                Game.DisableControlThisFrame(0, Control.LookRightOnly);
                Game.DisableControlThisFrame(0, Control.LookUp);
                Game.DisableControlThisFrame(0, Control.LookUpDown);
                Game.DisableControlThisFrame(0, Control.LookUpOnly);
                Game.DisableControlThisFrame(0, Control.Aim);
                Game.DisableControlThisFrame(0, Control.AccurateAim);
                Game.DisableControlThisFrame(0, Control.Cover);
                Game.DisableControlThisFrame(0, Control.Duck);
                Game.DisableControlThisFrame(0, Control.Jump);
                Game.DisableControlThisFrame(0, Control.SelectNextWeapon);
                Game.DisableControlThisFrame(0, Control.PrevWeapon);
                Game.DisableControlThisFrame(0, Control.WeaponSpecial);
                Game.DisableControlThisFrame(0, Control.WeaponSpecial2);
                Game.DisableControlThisFrame(0, Control.WeaponWheelLeftRight);
                Game.DisableControlThisFrame(0, Control.WeaponWheelNext);
                Game.DisableControlThisFrame(0, Control.WeaponWheelPrev);
                Game.DisableControlThisFrame(0, Control.WeaponWheelUpDown);
                Game.DisableControlThisFrame(0, Control.VehicleExit);
                Game.DisableControlThisFrame(0, Control.Enter);
                Game.DisableControlThisFrame(0, Control.Attack);
                Game.DisableControlThisFrame(0, Control.Attack2);
                Game.DisableControlThisFrame(0, Control.MeleeAttack1);
                Game.DisableControlThisFrame(0, Control.MeleeAttack2);
                Game.DisableControlThisFrame(0, Control.MeleeAttackLight);
                Game.DisableControlThisFrame(0, Control.MeleeAttackHeavy);
                Game.DisableControlThisFrame(0, Control.MeleeAttackAlternate);
                Game.DisableControlThisFrame(0, Control.MeleeBlock);
                Game.DisableControlThisFrame(0, Control.Reload);

                // Backspace on the main menu: don't let the player leave without saving.
                if (MenuPool != null && readyToClose && !finished && !typing && !MenuPool.IsAnyMenuOpen()) MainMenu.Visible = true;
            }
            await Task.FromResult(0);
        }

        private async Task CameraManagerTick()
        {
            if (MenuPool == null)
            {
                await Task.FromResult(0);
                return;
            }

            if (menuOpen)
            {
                HideHudAndRadarThisFrame();

                // Pick camera preset from whichever menu is showing.
                foreach (var kv in menuCameraIndex)
                {
                    if (kv.Key.Visible) { index = kv.Value; break; }
                }

                #region Manage rotation
                var xOffset = 0f;
                var yOffset = 0f;
                if ((Game.IsControlPressed(0, Control.ParachuteBrakeLeft) || Game.IsControlPressed(0, Control.ParachuteBrakeRight)) && !(Game.IsControlPressed(0, Control.ParachuteBrakeLeft) && Game.IsControlPressed(0, Control.ParachuteBrakeRight)))
                {
                    switch (index)
                    {
                        case 0: xOffset = 1.5f; yOffset = -1f; break;
                        case 1: xOffset = 0.85f; yOffset = -0.45f; break;
                        case 2: xOffset = 1.35f; yOffset = -0.4f; break;
                        case 3: xOffset = 1.0f; yOffset = -0.4f; break;
                        case 4: xOffset = 0.9f; yOffset = -0.4f; break;
                        case 5: xOffset = 0.8f; yOffset = -0.7f; break;
                        case 6: xOffset = 1.5f; yOffset = -1.0f; break;
                        default: xOffset = 0f; yOffset = 0.2f; break;
                    }
                    if (Game.IsControlPressed(0, Control.ParachuteBrakeRight))
                    {
                        xOffset *= -1f;
                    }
                }
                #endregion

                #region Decide camera position
                Vector3 pos;
                if (reverseCamera)
                    pos = GetOffsetFromEntityInWorldCoords(Game.PlayerPed.Handle, (CameraOffsets[index].Key.X + xOffset) * -1f, (CameraOffsets[index].Key.Y + yOffset) * -1f, CameraOffsets[index].Key.Z);
                else
                    pos = GetOffsetFromEntityInWorldCoords(Game.PlayerPed.Handle, (CameraOffsets[index].Key.X + xOffset), (CameraOffsets[index].Key.Y + yOffset), CameraOffsets[index].Key.Z);
                Vector3 pointAt = GetOffsetFromEntityInWorldCoords(Game.PlayerPed.Handle, CameraOffsets[index].Value.X, CameraOffsets[index].Value.Y, CameraOffsets[index].Value.Z);
                #endregion

                #region Head facing direction
                if (Game.IsControlPressed(0, Control.MoveLeftOnly))
                {
                    Game.PlayerPed.Task.LookAt(GetOffsetFromEntityInWorldCoords(Game.PlayerPed.Handle, 1.2f, .5f, .7f), 1100);
                }
                else if (Game.IsControlPressed(0, Control.MoveRightOnly))
                {
                    Game.PlayerPed.Task.LookAt(GetOffsetFromEntityInWorldCoords(Game.PlayerPed.Handle, -1.2f, .5f, .7f), 1100);
                }
                else
                {
                    Game.PlayerPed.Task.LookAt(GetOffsetFromEntityInWorldCoords(Game.PlayerPed.Handle, 0f, .5f, .7f), 1100);
                }
                #endregion

                #region Manage camera location
                if (!introPlaying)
                {
                    if (!DoesCamExist(CurrentCam))
                    {
                        CurrentCam = CreateCam("DEFAULT_SCRIPTED_CAMERA", true);
                        camera = new Camera(CurrentCam)
                        {
                            Position = pos,
                            FieldOfView = CameraFov
                        };

                        camera.PointAt(pointAt);
                        RenderScriptCams(true, false, 0, false, false);
                        camera.IsActive = true;
                    }
                    else
                    {
                        if (camera.Position != pos)
                        {
                            await UpdateCamera(camera, pos, pointAt, 1000);
                        }
                    }
                }

                if (index == 1 && camera != null)
                {
                    SetCamUseShallowDofMode(camera.GetHashCode(), true);
                    SetUseHiDof();
                    SetCamDofStrength(camera.GetHashCode(), 1);
                    SetCamFarDof(camera.GetHashCode(), 1);
                }
                #endregion
            }

            if (!MenuPool.IsAnyMenuOpen() && readyToClose && !typing)
            {
                if (finished)
                {
                    #region Menu closed after Save & Continue
                    readyToClose = false;
                    // Dark first: the camera, the pose and the board go behind it.
                    DoScreenFadeOut(500);
                    int dark = GetGameTimer() + 2000;
                    while (!IsScreenFadedOut() && GetGameTimer() < dark) await Delay(0);
                    menuOpen = false;
                    if (removeItems)
                    {
                        removeItems = false;
                        SetEntityCollision(Game.PlayerPed.Handle, true, true);
                        Game.PlayerPed.IsPositionFrozen = false;

                        reverseCamera = false;
                        if (camera != null)
                        {
                            ClearCamera();
                            camera = null;
                        }
                        ClearPedTasksImmediately(Game.PlayerPed.Handle);
                        ClearPedTasks(Game.PlayerPed.Handle);
                        RemoveBoard();
                        if (boardMovie != 0) { SetScaleformMovieAsNoLongerNeeded(ref boardMovie); boardMovie = 0; }
                    }

                    // Make sure the ped has exactly what the menu shows before pd_core reads it.
                    ApplyAppearance();

                    // pd_core creates the Qbox character, saves the look and spawns at the PD.
                    TriggerEvent("CharacterCreator:finished", firstName, lastName, male ? 0 : 1);
                    #endregion
                }
            }
            await Task.FromResult(0);
        }

        private async Task OnTick()
        {
            #region First Tick
            if (firstTick)
            {
                firstTick = false;

                MenuPool = new MenuPool();
                MainMenu = new UIMenu("Character Creator", "~b~NEW CHARACTER");
                var banner = new UIResRectangle();
                banner.Color = Color.FromArgb(255, 54, 108, 183);
                MainMenu.SetBannerType(banner);

                AddChooseSex();
                AddDetailsItems();
                AddHeritageMenu();
                AddFeaturesMenu();
                AddAppearanceMenu();
                AddApparelMenu();
                AddFinishButton();

                MainMenu.RefreshIndex();
                MenuPool.Add(MainMenu);
                MenuPool.RefreshIndex();
                menuCameraIndex[MainMenu] = 0;

                MainMenu.MouseEdgeEnabled = false;
                MainMenu.OnItemSelect += OnMainItemSelect;
            }
            #endregion

            if (!typing)
            {
                MenuPool.ProcessMenus();
            }

            await Task.FromResult(0);
        }

        internal static void ClearCamera()
        {
            camera.IsActive = false;
            RenderScriptCams(false, false, 0, false, false);
            DestroyCam(CurrentCam, false);
            CurrentCam = -1;
            camera.Delete();
        }

        #region Menu building
        public void AddChooseSex()
        {
            var genders = new List<dynamic> { "Male", "Female" };
            sexItem = new UIMenuListItem("Sex", genders, 0, "Select the gender of your Character.");
            MainMenu.AddItem(sexItem);

            MainMenu.OnListChange += async (sender, selectedItem, newIndex) =>
            {
                if (selectedItem != sexItem) return;

                male = newIndex == 0;
                hairTypes.Items = male ? maleHair : femaleHair;
                hairTypes.Index = 0;
                // No beards for women: the barber has none to take one off again.
                foreach (var o in overlays) if (o.MenOnly && !male) o.List.Index = 0;

                if (!await LoadSex()) return;      // changed again meanwhile

                ClearPedTasksImmediately(Game.PlayerPed.Handle);
                ClearPedTasks(Game.PlayerPed.Handle);
                RemoveBoard();
                CreatePoliceBoard();
                TriggerEvent("holdSign");
                lastApplied.Clear(); // force re-apply on the new ped
            };
        }

        public void AddDetailsItems()
        {
            nameItem = new UIMenuItem("Name", "Enter your character's first and last name.");
            nameItem.SetRightLabel("~r~Required");
            MainMenu.AddItem(nameItem);
        }

        public void AddHeritageMenu()
        {
            UIMenu submenu = MenuPool.AddSubMenu(MainMenu, "Heritage", "Select to choose your parents.");
            submenu.Subtitle.Color = Color.FromArgb(255, 54, 108, 183);
            submenu.Subtitle.Caption = "HERITAGE";
            menuCameraIndex[submenu] = 1;

            UIMenuHeritageWindow window = new UIMenuHeritageWindow(0, 0);
            submenu.AddWindow(window);

            List<dynamic> mothers = new List<dynamic> { "Hannah", "Aubrey", "Jasmine", "Gisele", "Amelia", "Isabella", "Zoe", "Ava", "Camila", "Violet", "Sophia", "Evelyn", "Nicole", "Ashley", "Grace", "Brianna", "Natalie", "Olivia", "Elizabeth", "Charlotte", "Emma", "Misty" };
            itemMothers = new UIMenuListItem("Mom", mothers, 0, "Select your Mom.");
            submenu.AddItem(itemMothers);

            List<dynamic> fathers = new List<dynamic> { "Benjamin", "Daniel", "Joshua", "Noah", "Andrew", "Juan", "Alex", "Isaac", "Evan", "Ethan", "Vincent", "Angel", "Diego", "Adrian", "Gabriel", "Michael", "Santiago", "Kevin", "Louis", "Samuel", "Anthony", "Claude", "Niko", "John" };
            itemFathers = new UIMenuListItem("Dad", fathers, 0, "Select your Dad.");
            submenu.AddItem(itemFathers);

            resemblance = new UIMenuSliderHeritageItem("Resemblance", "Select if your features are influenced more by your Mother or Father.", true);
            submenu.AddItem(resemblance);
            resemblance.Value = resemblance.Maximum / 2;

            skinTone = new UIMenuSliderHeritageItem("Skin Tone", "Select if your skin tone is influenced more by your Mother or Father.", true);
            submenu.AddItem(skinTone);
            skinTone.Value = skinTone.Maximum / 2;

            submenu.OnListChange += (sender, selectedItem, newIndex) =>
            {
                window.Index(itemMothers.Index, itemFathers.Index);
            };
        }

        private void AddGridFeature(UIMenu submenu, string name, List<dynamic> types, string top, string left, string right, string bottom, int xFeature, int yFeature, PointF[] presets, bool invertX = false, bool invertY = false)
        {
            var item = new UIMenuListItem(name, types, 0, "Grid");
            var panel = new UIMenuGridPanel(top, left, right, bottom, new PointF(0.5f, 0.5f));
            submenu.AddItem(item);
            item.AddPanel(panel);
            var fc = new FeatureControl { List = item, Grid = panel, XFeature = xFeature, YFeature = yFeature, InvertX = invertX, InvertY = invertY, Presets = presets };
            features.Add(fc);
            item.OnListChanged += (sender, newIndex) => OnFeatureChanged(fc, newIndex);
        }

        private void AddLineFeature(UIMenu submenu, string name, List<dynamic> types, string left, string right, int xFeature, float[] presets, bool invertX = false)
        {
            var item = new UIMenuListItem(name, types, 0, "Slider");
            var panel = new UIMenuHorizontalOneLineGridPanel(left, right, 0.5f);
            submenu.AddItem(item);
            item.AddPanel(panel);
            var pts = new PointF[presets.Length];
            for (int i = 0; i < presets.Length; i++) pts[i] = new PointF(presets[i], 0.5f);
            var fc = new FeatureControl { List = item, Line = panel, XFeature = xFeature, InvertX = invertX, Presets = pts };
            features.Add(fc);
            item.OnListChanged += (sender, newIndex) => OnFeatureChanged(fc, newIndex);
        }

        /// <summary>Fires both for left/right on the style list and while a panel is dragged.</summary>
        private void OnFeatureChanged(FeatureControl f, int newIndex)
        {
            if (newIndex != f.LastIndex)
            {
                // Style list changed: snap to that style's preset.
                f.LastIndex = newIndex;
                if (newIndex < f.Presets.Length) f.Value = f.Presets[newIndex];
                return;
            }

            object panel = (object)f.Grid ?? f.Line;
            if (!IsPanelPressed(panel)) return;
            var p = f.Grid != null ? f.Grid.CirclePosition : f.Line.CirclePosition;
            f.Value = new PointF(Clamp01(p.X), f.Grid != null ? Clamp01(p.Y) : 0.5f);
        }

        public void AddFeaturesMenu()
        {
            UIMenu submenu = MenuPool.AddSubMenu(MainMenu, "Features", "Select to alter your facial Features.");
            submenu.Subtitle.Color = Color.FromArgb(255, 54, 108, 183);
            submenu.Subtitle.Caption = "FEATURES";
            menuCameraIndex[submenu] = 1;

            // Panels: x left->right, y top->bottom, 0..1 (0.5 = neutral). GTA feature values: first named extreme = -1
            // (0 thin/wide, 1 up/down, 2 long/short, 3 crooked/curved, 4 up/down, 5 left/right, 6 up/down, 7 in/out,
            //  8 up/down, 9 in/out, 10 puffed/gaunt, 11 wide/squint, 12 fat/thin, 13 narrow/wide, 14 round/square,
            //  15 up/down, 16 in/out, 17 pointed/square, 18 chin bum).
            // Each style list entry snaps the dot to a preset: [Standard, option 2, option 3].
            AddGridFeature(submenu, "Brow", new List<dynamic> { "Standard", "Protruding", "Shallow" }, "Up", "In", "Out", "Down", 7, 6, P(.5f, .5f, .85f, .5f, .15f, .5f));
            AddLineFeature(submenu, "Eyes", new List<dynamic> { "Standard", "Wide", "Squint" }, "Squint", "Wide", 11, new[] { .5f, .85f, .15f }, invertX: true);
            AddGridFeature(submenu, "Nose", new List<dynamic> { "Standard", "Large", "Small" }, "Up", "Narrow", "Wide", "Down", 0, 1, P(.5f, .5f, .85f, .6f, .15f, .4f));
            AddGridFeature(submenu, "Nose Profile", new List<dynamic> { "Standard", "Crooked", "Curved" }, "Crooked", "Short", "Long", "Curved", 2, 3, P(.5f, .5f, .5f, .15f, .5f, .85f), invertX: true);
            AddGridFeature(submenu, "Nose Tip", new List<dynamic> { "Standard", "Broken", "Up Turned" }, "Tip Up", "Broken\nLeft", "Broken\nRight", "Tip Down", 5, 4, P(.5f, .5f, .85f, .5f, .5f, .15f));
            AddGridFeature(submenu, "Cheekbones", new List<dynamic> { "Standard", "Protruding", "Shallow" }, "Up", "In", "Out", "Down", 9, 8, P(.5f, .5f, .85f, .5f, .15f, .5f));
            AddLineFeature(submenu, "Cheeks", new List<dynamic> { "Standard", "Fat", "Thin" }, "Gaunt", "Puffed", 10, new[] { .5f, .85f, .15f }, invertX: true);
            AddLineFeature(submenu, "Lips", new List<dynamic> { "Standard", "Large", "Small" }, "Thin", "Fat", 12, new[] { .5f, .85f, .15f }, invertX: true);
            AddGridFeature(submenu, "Jaw", new List<dynamic> { "Standard", "Square", "Round" }, "Round", "Narrow", "Wide", "Square", 13, 14, P(.5f, .5f, .7f, .85f, .3f, .15f));
            AddGridFeature(submenu, "Chin Profile", new List<dynamic> { "Standard", "Large", "Small" }, "Up", "In", "Out", "Down", 16, 15, P(.5f, .5f, .85f, .5f, .15f, .5f));
            AddGridFeature(submenu, "Chin Shape", new List<dynamic> { "Standard", "Pointed", "Round" }, "Rounded", "Square", "Pointed", "Bum", 17, 18, P(.5f, .5f, .85f, .5f, .5f, .15f), invertX: true);
        }

        private static PointF[] P(float x0, float y0, float x1, float y1, float x2, float y2)
        {
            return new[] { new PointF(x0, y0), new PointF(x1, y1), new PointF(x2, y2) };
        }

        private void AddOverlay(UIMenu submenu, string name, List<dynamic> styles, int overlayId, int defaultIndex, string description, bool hasColour, UIMenuColorPanel.ColorPanelType colourType = UIMenuColorPanel.ColorPanelType.Hair)
        {
            var item = new UIMenuListItem(name, styles, defaultIndex, description);
            var opacity = new UIMenuPercentagePanel("Opacity", "0%", "100%");
            submenu.AddItem(item);
            item.AddPanel(opacity);
            UIMenuColorPanel colour = null;
            if (hasColour)
            {
                colour = new UIMenuColorPanel("Color", colourType);
                item.AddPanel(colour);
            }
            var oc = new OverlayControl
            {
                List = item,
                Opacity = opacity,
                Colour = colour,
                OverlayId = overlayId,
                ColourType = colourType == UIMenuColorPanel.ColorPanelType.Makeup ? 2 : 1,
            };
            overlays.Add(oc);

            // Fires while the opacity bar is dragged (and on style/colour changes). Only trust the
            // percentage while its bar is actually being dragged, because it is computed from the mouse X.
            item.OnListChanged += (sender, newIndex) =>
            {
                if (!IsPanelPressed(opacity)) return;
                // The getter divides by the panel background (431px) rather than the bar (413px), so it tops out ~0.96.
                oc.OpacityValue = Clamp01(opacity.Percentage * (431f / 413f));
            };
        }

        public void AddAppearanceMenu()
        {
            UIMenu submenu = MenuPool.AddSubMenu(MainMenu, "Appearance", "Select to change your Appearance.");
            submenu.Subtitle.Color = Color.FromArgb(255, 54, 108, 183);
            submenu.Subtitle.Caption = "APPEARANCE";
            menuCameraIndex[submenu] = 1;

            maleHair = new List<dynamic> {"Close Shave", "Buzzcut", "Faux Hawk", "Hipster", "Side Parting", "Shorter Cut", "Biker", "Ponytail", "Cornrows", "Slicked", "Short Brushed", "Spikey",
                "Caesar", "Chopped", "Dreads", "Long Hair", "Shaggy Curls", "Surfer Dude", "Short Side Part", "High Slicked Sides", "Long Slicked", "Hipster Youth", "Mullet" };

            femaleHair = new List<dynamic> {"Close Shave", "Short", "Layered Bob", "Pigtails", "Ponytail", "Braided Mohawk", "Braids", "Bob", "Faux Hawk", "French Twist", "Long Bob", "Loose Tied",
                "Pixie", "Shaved Bangs", "Top Knot", "Wavy Bob", "Pin Up Girl", "Messy Bun", "Flapper Bob", "Tight Bun", "Twisted Bob", "Big Bangs", "Braided Top Knot", "Mullet"};

            List<dynamic> eyebrows = new List<dynamic>{ "None", "Balanced", "Fashion", "Cleopatra", "Quizzical", "Femme", "Seductive", "Pinched", "Chola", "Triomphe", "Carefree", "Curvaceous", "Rodent",
                "Double Tram", "Thin", "Penciled", "Mother Plucker", "Straight and Narrow", "Natural", "Fuzzy", "Unkempt", "Caterpillar", "Regular", "Mediterranean", "Groomed", "Bushels",
                "Feathered", "Prickly", "Monobrow", "Winged", "Triple Tram", "Arched Tram", "Cutouts", "Fade Away", "Solo Tram" };

            List<dynamic> facialHair = new List<dynamic> { "Clean Shaven", "Light Stubble", "Balbo", "Circle Beard", "Goatee", "Chin", "Chin Fuzz", "Pencil Chin Strap", "Scruffy", "Musketeer", "Mustache",
                "Trimmed Beard", "Stubble", "Thin Circle Beard", "Horseshoe", "Pencil and Chops", "Chin Strap Beard", "Balbo and Sideburns", "Mutton Chops", "Scruffy Beard", "Curly",
                "Curly and Deep Stranger", "Handlebar", "Faustic", "Otto and Patch", "Otto and Full Stranger", "Light Franz", "The Hampstead", "The Ambrose", "Lincoln Curtain" };

            List<dynamic> blemishes = new List<dynamic> { "None", "Measles", "Pimples", "Spots", "Break Out", "Blackheads", "Build Up", "Pustules", "Zits", "Full Acne", "Acne", "Cheek Rash", "Face Rash",
                "Picker", "Puberty", "Eyesore", "Chin Rash", "Two Face", "T Zone", "Greasy", "Marked", "Acne Scarring", "Full Acne Scarring", "Cold Sores", "Impetigo" };

            List<dynamic> skinAging = new List<dynamic> { "None", "Crow's Feet", "First Signs", "Middle Aged", "Worry Lines", "Depression", "Distinguished", "Aged", "Weathered", "Wrinkled", "Sagging", "Tough Life",
                "Vintage", "Retired", "Junkie", "Geriatric" };

            List<dynamic> skinComplexion = new List<dynamic> { "None", "Rosy Cheeks", "Stubble Rash", "Hot Flush", "Sunburn", "Bruised", "Alchoholic", "Patchy", "Totem", "Blood Vessels", "Damaged", "Pale", "Ghostly" };

            List<dynamic> molesAndFreckles = new List<dynamic>{"None", "Cherub", "All Over", "Irregular", "Dot Dash", "Over the Bridge", "Baby Doll", "Pixie", "Sun Kissed", "Beauty Marks", "Line Up", "Modelesque",
                "Occasional", "Speckled", "Rain Drops", "Double Dip", "One Sided", "Pairs", "Growth" };

            List<dynamic> skinDamage = new List<dynamic> { "None", "Uneven", "Sandpaper", "Patchy", "Rough", "Leathery", "Textured", "Coarse", "Rugged", "Creased", "Cracked", "Gritty" };

            List<dynamic> eyecolors = new List<dynamic>{"Green", "Emerald", "Light Blue", "Ocean Blue", "Light Brown", "Dark Brown", "Hazel", "Dark Gray", "Light Gray", "Pink", "Yellow", "Purple", "Blackout",
                "Shades of Gray", "Tequila Sunrise", "Atomic", "Warp", "ECola", "Space Ranger", "Ying Yang", "Bullseye", "Lizard", "Dragon", "Extra Terrestrial", "Goat", "Smiley", "Possessed",
                "Demon", "Infected", "Alien", "Undead", "Zombie"};

            List<dynamic> eyeMakeup = new List<dynamic> {"None", "Smoky Black", "Bronze", "Soft Gray", "Retro Glam", "Natural Look", "Cat Eyes", "Chola", "Vamp", "Vinewood Glamour", "Bubblegum", "Aqua Dream",
                "Pin up", "Purple Passion", "Smoky Cat Eye", "Smoldering Ruby", "Pop Princess","Guyliner","Blood Tears", "Heavy Metal", "Sorrow", "Prince of Darkness", "Rocker", "Goth", "Punk", "Devastated"  };

            List<dynamic> lipstick = new List<dynamic> { "None", "Color Matte", "Color Gloss", "Lined Matte", "Lined Gloss", "Heavy Lined Matte", "Heavy Lined Gloss", "Lined Nude Matte", "Liner Nude Gloss",
                "Smudged", "Geisha" };

            hairTypes = new UIMenuListItem("Hair", male ? maleHair : femaleHair, 0, "Hair");
            hairColour = new UIMenuColorPanel("Color", UIMenuColorPanel.ColorPanelType.Hair);
            hairHighlight = new UIMenuColorPanel("Highlight", UIMenuColorPanel.ColorPanelType.Hair);
            submenu.AddItem(hairTypes);
            hairTypes.AddPanel(hairColour);
            hairTypes.AddPanel(hairHighlight);

            // Overlay ids (SetPedHeadOverlay): 0 blemishes, 1 facial hair, 2 eyebrows, 3 ageing,
            // 4 makeup, 6 complexion, 7 sun damage, 8 lipstick, 9 moles/freckles.
            AddOverlay(submenu, "Eyebrows", eyebrows, 2, 1, "      Eyebrows", true);
            AddOverlay(submenu, "Facial Hair", facialHair, 1, 0, "      Facial Hair", true);
            overlays[overlays.Count - 1].MenOnly = true;
            AddOverlay(submenu, "Blemishes", blemishes, 0, 0, "      Blemishes", false);
            AddOverlay(submenu, "Skin Aging", skinAging, 3, 0, "      Aging", false);
            AddOverlay(submenu, "Skin Complexion", skinComplexion, 6, 0, "      Complexion", false);
            AddOverlay(submenu, "Moles & Freckles", molesAndFreckles, 9, 0, "      Details", false);
            AddOverlay(submenu, "Skin Damage", skinDamage, 7, 0, "      Damage", false);

            eyeColorTypes = new UIMenuListItem("Eye Color", eyecolors, 0, "Select eye color");
            submenu.AddItem(eyeColorTypes);

            AddOverlay(submenu, "Eye Makeup", eyeMakeup, 4, 0, "      Eye Makeup", false);
            // The game's own numbers (CC_MKUP_n): 16-31 are face paints and 33 Stars n Stripes, so Guyliner is 32.
            overlays[overlays.Count - 1].Styles = new[] { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 32, 34, 35, 36, 37, 38, 39, 40, 41 };
            AddOverlay(submenu, "Lipstick", lipstick, 8, 0, "    Lipstick", true, UIMenuColorPanel.ColorPanelType.Makeup);
        }

        public void AddApparelMenu()
        {
            UIMenu submenu = MenuPool.AddSubMenu(MainMenu, "Apparel", "Select to change your Apparel.");
            submenu.Subtitle.Color = Color.FromArgb(255, 54, 108, 183);
            submenu.Subtitle.Caption = "APPAREL";
            menuCameraIndex[submenu] = 0;

            List<dynamic> styles = new List<dynamic> { "Street", "Formal", "Casual" };
            apparelStyle = new UIMenuListItem("Style", styles, 0, "Make changes to your Apparel.");
            submenu.AddItem(apparelStyle);
        }

        public void AddFinishButton()
        {
            finishItem = new UIMenuItem("Save & Continue", "Ready to finish?", Color.FromArgb(120, 54, 108, 183), Color.FromArgb(255, 54, 108, 183));
            finishItem.HighlightedTextColor = Color.FromArgb(255, 255, 255, 255);
            MainMenu.AddItem(finishItem);
        }
        #endregion

        #region Name / DOB entry and finishing
        private void OnMainItemSelect(UIMenu sender, UIMenuItem item, int itemIndex)
        {
            if (item == nameItem)
            {
                // pd_core shows an ox_lib input dialog and answers with CharacterCreator:setName.
                typing = true;
                TriggerEvent("pd_core:requestName", firstName, lastName);
            }
            else if (item == finishItem)
            {
                if (string.IsNullOrEmpty(firstName) || string.IsNullOrEmpty(lastName))
                {
                    Notify("~r~Enter a first and last name before continuing.");
                    return;
                }
                finished = true;
                MenuPool.CloseAllMenus();
            }
        }

        private void UpdateBoardName()
        {
            var name = (firstName + " " + lastName).Trim();
            boardName = string.IsNullOrEmpty(name) ? "New Character" : name;
        }

        private static void Notify(string message)
        {
            Screen.ShowNotification(message);
        }

        private void OnNameEntered(dynamic first, dynamic last)
        {
            typing = false;
            string f = first as string, l = last as string;
            if (string.IsNullOrWhiteSpace(f) || string.IsNullOrWhiteSpace(l)) return; // cancelled
            firstName = f.Trim();
            lastName = l.Trim();
            nameItem.SetRightLabel(firstName + " " + lastName);
            UpdateBoardName();
        }
        #endregion

        #region Applying the menu to the ped
        // Panel 0..1 (0.5 neutral) -> GTA -1..1
        private static float Centered(float v) => Math.Max(-1f, Math.Min(1f, (v - 0.5f) * 2f));

        /// <summary>Push our stored values back into the panels so they draw correctly (runs after the menu draws).</summary>
        private void SyncPanels()
        {
            foreach (var f in features)
            {
                if (f.Grid != null) f.Grid.CirclePosition = f.Value;
                else f.Line.CirclePosition = f.Value;
            }
            foreach (var o in overlays)
            {
                o.Opacity.Percentage = o.OpacityValue;
            }
        }

        private string FeatureState()
        {
            var parts = new List<string>();
            foreach (var f in features) parts.Add(f.Value.X.ToString("0.00") + "," + f.Value.Y.ToString("0.00"));
            return string.Join("|", parts);
        }

        private string OverlayState()
        {
            var parts = new List<string>();
            foreach (var o in overlays)
            {
                parts.Add((o.MenOnly && !male ? 0 : o.List.Index) + ":" + o.OpacityValue.ToString("0.00") + ":" + (o.Colour?.CurrentSelection ?? 0));
            }
            return string.Join("|", parts);
        }

        /// <summary>Runs apply only if this part's state (or the ped) changed since it was last applied.</summary>
        private bool ApplyIfChanged(string key, string state, Action apply, bool force)
        {
            state = Game.PlayerPed.Handle + "#" + state;
            if (!force && lastApplied.TryGetValue(key, out var prev) && prev == state) return false;
            lastApplied[key] = state;
            apply();
            return true;
        }

        private async Task ApplyTick()
        {
            if (menuOpen && MenuPool != null && itemMothers != null)
            {
                SyncPanels();
                // It stays on Clean Shaven for a woman, whatever is pressed (the barber couldn't take a beard off her).
                foreach (var o in overlays) if (o.MenOnly && !male && o.List.Index != 0) o.List.Index = 0;

                // Features are cheap and are what the grids drag, so check them every frame for smooth movement.
                ApplyIfChanged("features", FeatureState(), ApplyFeatures, false);

                if (GetGameTimer() - lastApplyTime >= 100)
                {
                    lastApplyTime = GetGameTimer();
                    ApplyAppearance(false);
                }
            }
            await Task.FromResult(0);
        }

        private void ApplyAppearance(bool force = true)
        {
            if (itemMothers == null) return;
            // Head blend first; hair colour, overlays and features get re-applied after a blend change.
            bool blendChanged = ApplyIfChanged("heritage",
                itemMothers.Index + "," + itemFathers.Index + "," + resemblance.Value + "," + skinTone.Value, ApplyHeritage, force);
            ApplyIfChanged("features", FeatureState(), ApplyFeatures, force || blendChanged);
            ApplyIfChanged("hair", (male ? "m" : "f") + hairTypes.Index + "," + hairColour.CurrentSelection + "," + hairHighlight.CurrentSelection, ApplyHair, force || blendChanged);
            ApplyIfChanged("overlays", OverlayState(), ApplyOverlays, force || blendChanged);
            ApplyIfChanged("eyes", eyeColorTypes.Index.ToString(), () => SetPedEyeColor(Game.PlayerPed.Handle, eyeColorTypes.Index), force);
            ApplyIfChanged("apparel", (male ? "m" : "f") + apparelStyle.Index, ApplyApparel, force);
        }

        private void ApplyHeritage()
        {
            // Mom ids are 21-41 + 45 (Misty); dad ids are 0-20 + 42-44 (Claude, Niko, John).
            int mi = itemMothers.Index, di = itemFathers.Index;
            int mom = mi < 21 ? 21 + mi : 45;
            int dad = di < 21 ? di : 42 + (di - 21);
            float shapeMix = resemblance.Maximum > 0 ? (float)resemblance.Value / resemblance.Maximum : 0.5f;
            float skinMix = skinTone.Maximum > 0 ? (float)skinTone.Value / skinTone.Maximum : 0.5f;
            SetPedHeadBlendData(Game.PlayerPed.Handle, mom, dad, 0, mom, dad, 0, shapeMix, skinMix, 0f, false);
        }

        private void ApplyFeatures()
        {
            int ped = Game.PlayerPed.Handle;
            foreach (var f in features)
            {
                if (f.XFeature >= 0) SetPedFaceFeature(ped, f.XFeature, f.InvertX ? -Centered(f.Value.X) : Centered(f.Value.X));
                if (f.YFeature >= 0) SetPedFaceFeature(ped, f.YFeature, f.InvertY ? -Centered(f.Value.Y) : Centered(f.Value.Y));
            }
        }

        private void ApplyHair()
        {
            int ped = Game.PlayerPed.Handle;
            int hairMax = GetNumberOfPedDrawableVariations(ped, 2);
            int hair = hairMax > 0 ? Math.Min(hairTypes.Index, hairMax - 1) : 0;
            SetPedComponentVariation(ped, 2, hair, 0, 0);
            SetPedHairColor(ped, hairColour.CurrentSelection, hairHighlight.CurrentSelection);
        }

        private void ApplyOverlays()
        {
            int ped = Game.PlayerPed.Handle;
            // First list entry is always "None"/"Clean Shaven".
            foreach (var o in overlays)
            {
                if (o.List.Index == 0 || (o.MenOnly && !male))
                {
                    SetPedHeadOverlay(ped, o.OverlayId, 255, 0f);
                    continue;
                }
                int style = o.List.Index - 1;
                if (o.Styles != null) style = o.Styles[Math.Min(style, o.Styles.Length - 1)];
                style = Math.Min(style, Math.Max(0, GetPedHeadOverlayNum(o.OverlayId) - 1));
                SetPedHeadOverlay(ped, o.OverlayId, style, o.OpacityValue);
                if (o.Colour != null)
                {
                    SetPedHeadOverlayColor(ped, o.OverlayId, o.ColourType, o.Colour.CurrentSelection, o.Colour.CurrentSelection);
                }
            }
        }

        private void ApplyApparel()
        {
            int ped = Game.PlayerPed.Handle;
            var outfit = (male ? MaleOutfits : FemaleOutfits)[Math.Min(apparelStyle.Index, 2)];
            foreach (var c in outfit)
            {
                int max = GetNumberOfPedDrawableVariations(ped, c[0]);
                int drawable = max > 0 ? Math.Min(c[1], max - 1) : 0;
                SetPedComponentVariation(ped, c[0], drawable, c[2], 0);
            }
        }
        #endregion

        private async void OpenMenu()
        {
            readyToClose = false;
            finished = false;
            menuOpen = true;
            lastApplied.Clear();

            removeItems = true;
            DoScreenFadeOut(0);
            SetEntityCoords(PlayerPedId(), 402.9f, -996.86f, -99f, false, false, false, true);
            SetEntityHeading(PlayerPedId(), 181.01f);

            await Delay(500);

            #region Set player model
            await LoadSex();
            #endregion

            #region Holding board
            string MaleAnimDict = "mp_character_creation@customise@male_a";
            API.RequestAnimDict(MaleAnimDict);
            while (!API.HasAnimDictLoaded(MaleAnimDict))
            {
                await Delay(0);
            }

            introPlaying = true;

            SetEntityCollision(Game.PlayerPed.Handle, true, true);
            Game.PlayerPed.IsPositionFrozen = false;

            await Delay(2000);

            Vector3 pos = GetOffsetFromEntityInWorldCoords(Game.PlayerPed.Handle, CameraOffsets[0].Key.X, CameraOffsets[0].Key.Y, CameraOffsets[0].Key.Z);
            Vector3 pointAt = GetOffsetFromEntityInWorldCoords(Game.PlayerPed.Handle, CameraOffsets[0].Value.X, CameraOffsets[0].Value.Y, CameraOffsets[0].Value.Z);
            await UpdateCamera(camera, new Vector3(402.92f, -1000.72f, -99.01f), pointAt, 0);

            SetEntityCoords(PlayerPedId(), 405.59f, -997.18f, -99.00f, false, false, false, true);
            SetEntityHeading(PlayerPedId(), 90.00f);
            await Delay(100);

            // Only now, standing at the door: nothing moves into place in view.
            DoScreenFadeIn(1500);
            await UpdateCamera(camera, new Vector3(pos.X, pos.Y, pos.Z), pointAt, 5000);

            RemoveBoard();
            CreatePoliceBoard();
            TriggerEvent("mugshotIntro");
            await Delay(7000);

            introPlaying = false;

            API.TaskPlayAnim(Game.PlayerPed.Handle, MaleAnimDict, "loop", 0, 0, -1, 49, 0, false, false, false);
            #endregion

            MainMenu.Visible = true;
            readyToClose = true;
        }

        private int CreateScaleformHandle(string name, int model)
        {
            int handle = 0;
            if (!API.IsNamedRendertargetRegistered(name))
            {
                API.RegisterNamedRendertarget(name, false);
            }

            if (!API.IsNamedRendertargetLinked((uint)model))
            {
                API.LinkNamedRendertarget((uint)model);
            }

            if (API.IsNamedRendertargetRegistered(name))
            {
                handle = API.GetNamedRendertargetRenderId(name);
            }
            return handle;
        }

        /// <summary>The body for `male` as it is now. False when the sex was changed again before it had loaded.</summary>
        private async Task<bool> LoadSex()
        {
            int mine = ++modelLoads;
            return male ? await LoadModel("mp_m_freemode_01", 1f, mine) : await LoadModel("mp_f_freemode_01", 0f, mine);
        }

        private async Task<bool> LoadModel(string modelName, float shapeMix, int mine)
        {
            uint model = (uint)GetHashKey(modelName);

            if (!HasModelLoaded(model))
            {
                RequestModel(model);
                while (!HasModelLoaded(model))
                {
                    await BaseScript.Delay(0);
                }
            }
            if (mine != modelLoads) { SetModelAsNoLongerNeeded(model); return false; }

            int maxHealth = Game.PlayerPed.MaxHealth;
            int maxArmour = Game.Player.MaxArmor;
            int health = Game.PlayerPed.Health;
            int armour = Game.PlayerPed.Armor;

            SetPlayerModel(Game.Player.Handle, model);
            SetModelAsNoLongerNeeded(model);

            Game.Player.MaxArmor = maxArmour;
            Game.PlayerPed.MaxHealth = maxHealth;
            Game.PlayerPed.Health = health;
            Game.PlayerPed.Armor = armour;

            ClearPedDecorations(Game.PlayerPed.Handle);
            ClearPedFacialDecorations(Game.PlayerPed.Handle);
            SetPedDefaultComponentVariation(Game.PlayerPed.Handle);
            SetPedHairColor(Game.PlayerPed.Handle, 0, 0);
            SetPedEyeColor(Game.PlayerPed.Handle, 0);
            ClearAllPedProps(Game.PlayerPed.Handle);
            SetPedHeadBlendData(Game.PlayerPed.Handle, 31, 6, 0, 31, 6, 0, shapeMix, 0.5f, 0f, false);
            return true;
        }

        private void RemoveBoard()
        {
            boardGeneration++; // stops the previous board's draw loop
            DeleteObject(ref signProp1);
            DeleteObject(ref signProp2);
        }

        private async void CreatePoliceBoard()
        {
            int myGeneration = boardGeneration;
            int player = API.GetPlayerPed(-1);
            signObject1 = API.GetHashKey("prop_police_id_board");
            signObject2 = API.GetHashKey("prop_police_id_text");

            // An object whose model isn't in memory isn't made: on a first join the hands stayed empty.
            foreach (int m in new[] { signObject1, signObject2 }) API.RequestModel((uint)m);
            int until = GetGameTimer() + 10000;
            while (!(HasModelLoaded((uint)signObject1) && HasModelLoaded((uint)signObject2)) && GetGameTimer() < until) await Delay(0);
            if (myGeneration != boardGeneration) return;      // another board was asked for meanwhile
            player = API.GetPlayerPed(-1);

            signProp1 = API.CreateObject(signObject1, 1, 1, 1, true, true, false);
            signProp2 = API.CreateObject(signObject2, 1, 1, 1, true, true, false);

            API.AttachEntityToEntity(signProp1, player, API.GetPedBoneIndex(API.GetPlayerPed(-1), 58868), 0.12f, 0.24f, 0.0f, 5.0f, 0.0f, 70.0f, true, true, false, false, 2, true);
            API.AttachEntityToEntity(signProp2, player, API.GetPedBoneIndex(API.GetPlayerPed(-1), 58868), 0.12f, 0.24f, 0.0f, 5.0f, 0.0f, 70.0f, true, true, false, false, 2, true);

            int ScaleformHandle = CreateScaleformHandle("ID_Text", signObject2);

            foreach (int m in new[] { signObject1, signObject2 }) SetModelAsNoLongerNeeded((uint)m);
            if (boardMovie == 0) boardMovie = API.RequestScaleformMovie("MUGSHOT_BOARD_01");
            int ScaleformMovie = boardMovie;
            while (!API.HasScaleformMovieLoaded(ScaleformMovie) && myGeneration == boardGeneration)
            {
                await Delay(0);
            }

            while (API.HasScaleformMovieLoaded(ScaleformMovie) && myGeneration == boardGeneration)
            {
                API.PushScaleformMovieFunction(ScaleformMovie, "SET_BOARD");
                API.PushScaleformMovieFunctionParameterString(boardName);
                API.PushScaleformMovieFunctionParameterString("0000000001");
                API.PushScaleformMovieFunctionParameterString("LOS SANTOS POLICE DEPT");
                API.PushScaleformMovieFunctionParameterString("");
                API.PushScaleformMovieFunctionParameterInt(0); // No visible effect
                API.PushScaleformMovieFunctionParameterInt(1); // GTA Online Character level
                API.PushScaleformMovieFunctionParameterInt(0); // No visible effect
                API.PopScaleformMovieFunctionVoid();

                API.SetTextRenderId(ScaleformHandle);
                Function.Call((Hash)0x40332D115A898AF5, ScaleformMovie, true);
                API.SetUiLayer(4);
                Function.Call((Hash)0xc6372ecd45d73bcd, ScaleformMovie, true);
                API.DrawScaleformMovie(ScaleformMovie, 0.4f, 0.35f, 0.8f, 0.75f, 255, 255, 255, 255, 255);
                API.SetTextRenderId(API.GetDefaultScriptRendertargetRenderId());
                Function.Call((Hash)0x40332D115A898AF5, ScaleformMovie, false);
                await Delay(0);
            }
            // (The movie is let go when the creator closes: the game doesn't count requests, and letting it go here
            // took it from the next board, whose name stayed blank.)
        }
    }
}
