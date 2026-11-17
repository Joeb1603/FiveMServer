using System;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using static CitizenFX.Core.Native.API;

namespace CarModShop
{
    /// <summary>
    /// Rockstar's car mod camera (UPDATE_CARMOD_CAMERA): an orbit round the car. Each page (and some rows)
    /// gives a side of the car, an angle, a height above the ground and a distance (from the crawl). The
    /// player turns it freely: the right stick, or on PC dragging with the left mouse button held (their
    /// menu cursor), turns it round the car and moves it up and down within the page's height limits.
    /// A new page puts it back on that page's own angle and height, as theirs. Only the two country shops
    /// (v_carmod3) limit the turn, so it can't go through their walls; the airport limits it for big
    /// vehicles. Zoom: hold LT on a pad, or Left Shift toggles it on a keyboard (their caZoomInput). Their
    /// field of view (42.5, 32.5 zoomed; 52 and 42 for big vehicles) and slight hand-held shake.
    /// </summary>
    public class ShopCamera
    {
        // Their tweakables (carmod_shop_core.sch).
        private const float Fov = 42.5f, ZoomedFov = 32.5f, BigFov = 52f, BigZoomedFov = 42f;
        private const float BigLength = 5.5f, BigWidth = 2.6f;
        private const float Shake = 0.15f;
        // Inputs: the right stick (as their stick helper reads it), cursor movement and its button, their zoom inputs.
        private const int RightX = 220, RightY = 221, /* INPUT_SCRIPT_RIGHT_AXIS_X/Y: their GET_CONTROL_VALUE_OF_ANALOGUE_STICKS_UNBOUND */ CursorX = 239, CursorY = 240, CursorAccept = 237;
        private const int ZoomPad = 207 /* FRONTEND_LT */, ZoomKey = 209 /* FRONTEND_LS: Left Shift */;

        private int cam;
        private float angle, height, radius = 4.9225f;
        private float targetAngle, targetHeight, targetRadius = 4.9225f;
        private float minZ = -10f, maxZ = 10f;
        private string side = "";
        private Vector3 look, targetLook;
        private float userAngle, userHeight;   // the player's turn and lift, on top of the page's own
        private float zoom;                    // 0..1, their fCamZoomAlpha
        private bool zoomToggle, dragging, big;
        private float lastCursorX, lastCursorY;
        private float clipped = -1f;           // ours: the distance the walls leave (see Place)

        /// <summary>The shop's interior: "v_carmod3" (country) and "v_carmod" (airport) limit the turn.</summary>
        public string Interior = "";
        public bool Active => cam != 0;
        public bool Zoomed => zoom > 0.5f;

        public void Start(int veh)
        {
            Stop();
            cam = CreateCam("DEFAULT_SCRIPTED_CAMERA", true);
            Vector3 min = Vector3.Zero, max = Vector3.Zero;
            GetModelDimensions((uint)GetEntityModel(veh), ref min, ref max);
            uint model = (uint)GetEntityModel(veh);
            big = model == (uint)GetHashKey("sabregt") || model == (uint)GetHashKey("sabregt2")
                || Math.Abs(max.Y - min.Y) >= BigLength || Math.Abs(max.X - min.X) > BigWidth;
            SetCamFov(cam, big ? BigFov : Fov);
            ShakeCam(cam, "HAND_SHAKE", Shake);
            angle = targetAngle;
            height = targetHeight;
            radius = targetRadius;
            look = targetLook;
            userAngle = userHeight = 0f;
            zoom = 0f;
            zoomToggle = dragging = false;
            clipped = -1f;
            Place(veh, 1f);
            SetCamActive(cam, true);
            RenderScriptCams(true, false, 0, true, false);
        }

        public void Stop()
        {
            if (cam == 0) return;
            SetCamActive(cam, false);
            RenderScriptCams(false, false, 0, true, false);
            DestroyCam(cam, false);
            cam = 0;
        }

        /// <summary>Their camera sides turn the heading first (UPDATE_CARMOD_CAMERA): rear -180, left +90,
        /// right -90 (the rear corners as the sides), then their angle is added.</summary>
        public static float Side(string cam)
        {
            switch (cam)
            {
                case "MOD_CAM_REAR": return -180f;
                case "MOD_CAM_SIDE_L": case "MOD_CAM_REAR_L": return 90f;
                case "MOD_CAM_SIDE_R": case "MOD_CAM_REAR_R": return -90f;
                default: return 0f;
            }
        }

        /// <summary>Aim for a page (or a row on it): their side and angle, height, distance and look offset.
        /// A change puts the player's own turn back to nothing, as theirs.</summary>
        public void Target(string cam, float angleDeg, float heightAboveGround, float distance, Vector3 lookOffset, float min, float max)
        {
            float a = Side(cam) + angleDeg;
            float h = Math.Max(min, Math.Min(max, heightAboveGround));
            float r = distance > 0.5f ? distance : 4.9225f;
            if (a != targetAngle || h != targetHeight || r != targetRadius || cam != side)
            {
                userAngle = 0f;
                userHeight = 0f;
            }
            side = cam ?? "";
            targetAngle = a;
            targetHeight = h;
            targetRadius = r;
            targetLook = lookOffset;
            minZ = min;
            maxZ = max;
        }

        /// <summary>Dev: turn by so many degrees, as a drag would.</summary>
        public void Orbit(float degrees) { userAngle += degrees; Clamp(); }

        /// <summary>Reads the player's turn, lift and zoom (every frame while the menu is open).</summary>
        public void Input(float dt)
        {
            if (cam == 0) return;
            float frames = dt * 30f;   // their numbers are per frame at 30 fps
            bool keyboard = IsInputDisabled(2);
            if (keyboard)
            {
                // Their HANDLE_MENU_CURSOR: the cursor shows; holding the left button drags the camera.
                SetMouseCursorActiveThisFrame();
                float x = GetDisabledControlNormal(2, CursorX), y = GetDisabledControlNormal(2, CursorY);
                if (IsDisabledControlPressed(2, CursorAccept))
                {
                    SetMouseCursorSprite(4);   // grabbing hand
                    // (a jump of a third of the screen in one frame is the cursor being warped, not a drag)
                    if (dragging && Math.Abs(x - lastCursorX) < 0.33f && Math.Abs(y - lastCursorY) < 0.33f)
                    {
                        userAngle -= (x - lastCursorX) * 200f;
                        userHeight += (y - lastCursorY) * 30f;
                    }
                    dragging = true;
                }
                else
                {
                    SetMouseCursorSprite(3);   // open hand: a drag can start
                    dragging = false;
                }
                lastCursorX = x;
                lastCursorY = y;
                if (IsDisabledControlJustReleased(2, ZoomKey) || IsControlJustReleased(2, ZoomKey)) zoomToggle = !zoomToggle;
            }
            else
            {
                dragging = false;
                zoomToggle = false;
                // Their GET_CONTROL_VALUE_OF_ANALOGUE_STICKS_UNBOUND: -128..127, X flipped, a dead zone of 16.
                float sx = -GetDisabledControlUnboundNormal(2, RightX) * 128f;
                float sy = GetDisabledControlUnboundNormal(2, RightY) * 128f;
                if (IsLookInverted()) sy = -sy;
                if (Math.Abs(sx) > 16f) userAngle += sx * 0.025f * frames;
                if (Math.Abs(sy) > 16f) userHeight += sy * 0.001f * frames;
            }
            Clamp();

            bool zoomIn = zoomToggle || IsDisabledControlPressed(2, ZoomPad) && !keyboard;
            if (zoomIn) zoom = Math.Min(1f, zoom + 0.05f * frames);
            else zoom = Math.Max(0f, zoom - 0.05f * frames);
            float fov = big ? BigFov + (BigZoomedFov - BigFov) * zoom : Fov + (ZoomedFov - Fov) * zoom;
            SetCamFov(cam, fov);
            SetCamShakeAmplitude(cam, (1f - zoom) * Shake);
        }

        /// <summary>Their limits: the height stays within the page's, and the country shops and the airport
        /// (big vehicles only) limit the turn on each side of the car.</summary>
        private void Clamp()
        {
            float page = targetAngle - Side(side);   // their fRotationAngle = page angle + the player's turn
            float total = page + userAngle;
            float lo = float.MinValue, hi = float.MaxValue;
            if (Interior == "v_carmod3")
            {
                switch (side)
                {
                    case "MOD_CAM_FRONT": lo = -32f; hi = 120f; break;
                    case "MOD_CAM_REAR": lo = -20f; hi = 37.075f; break;
                    case "MOD_CAM_SIDE_L": case "MOD_CAM_REAR_L": lo = -116f; hi = 37.075f; break;
                    case "MOD_CAM_SIDE_R": case "MOD_CAM_REAR_R": lo = -90f; hi = 80f; break;
                }
            }
            else if (Interior == "v_carmod" && big)
            {
                switch (side)
                {
                    case "MOD_CAM_FRONT": case "MOD_CAM_REAR": lo = -120f; hi = 120f; break;
                    case "MOD_CAM_SIDE_L": case "MOD_CAM_SIDE_R": case "MOD_CAM_REAR_L": case "MOD_CAM_REAR_R": lo = -60f; hi = 60f; break;
                }
            }
            if (total < lo) userAngle = lo - page;
            if (total > hi) userAngle = hi - page;
            float z = targetHeight + userHeight;
            if (z < minZ) userHeight = minZ - targetHeight;
            if (z > maxZ) userHeight = maxZ - targetHeight;
        }

        public void Update(int veh, float dt)
        {
            if (cam == 0 || !DoesEntityExist(veh)) return;
            float k = 1f - (float)Math.Pow(0.0005, dt); // about 9/10 of the way in a quarter of a second
            angle += Delta(angle, targetAngle + userAngle) * k;
            height += (targetHeight + userHeight - height) * k;
            radius += (targetRadius - radius) * k;
            look += (targetLook - look) * k;
            Place(veh, k);
        }

        private static float Delta(float from, float to)
        {
            float d = (to - from) % 360f;
            if (d > 180f) d -= 360f;
            if (d < -180f) d += 360f;
            return d;
        }

        /// <summary>Ours: their camera has no collision, so a car stopped against a wall or the shop door (the
        /// country shops) put it inside the wall. A line from the car out to the camera stops it 0.3 m short of
        /// whatever it meets; it comes in at once and eases back out (k, the frame's easing) when clear.</summary>
        private float Clear(int veh, Vector3 car, float z, float sin, float cos, float k)
        {
            float want = radius;
            var from = new Vector3(car.X, car.Y, z);
            var to = new Vector3(car.X - radius * sin, car.Y + radius * cos, z);
            int test = StartExpensiveSynchronousShapeTestLosProbe(from.X, from.Y, from.Z, to.X, to.Y, to.Z, 1 | 16, veh, 7);
            bool hit = false;
            Vector3 end = Vector3.Zero, normal = Vector3.Zero;
            int entity = 0;
            GetShapeTestResult(test, ref hit, ref end, ref normal, ref entity);
            if (hit) want = Math.Max(0.6f, (end - from).Length() - 0.3f);
            clipped = clipped < 0f || want < clipped ? want : clipped + (want - clipped) * k;
            return Math.Min(clipped, radius);
        }

        private void Place(int veh, float k)
        {
            Vector3 car = GetEntityCoords(veh, true);
            float ground = car.Z - GetEntityHeightAboveGround(veh);
            float heading = GetEntityHeading(veh) + angle;
            double rad = heading * Math.PI / 180.0;
            float sin = (float)Math.Sin(rad), cos = (float)Math.Cos(rad);
            float r = Clear(veh, car, ground + height, sin, cos, k);
            // Their GET_OFFSET_FROM_COORD_AND_HEADING_IN_WORLD_COORDS(car, heading, <<0, radius, 0>>).
            var pos = new Vector3(car.X - r * sin, car.Y + r * cos, ground + height);
            SetCamCoord(cam, pos.X, pos.Y, pos.Z);
            Vector3 at = GetOffsetFromEntityInWorldCoords(veh, look.X, look.Y, look.Z);
            PointCamAtCoord(cam, at.X, at.Y, at.Z);
        }
    }
}
