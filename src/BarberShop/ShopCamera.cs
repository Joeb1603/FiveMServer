using System;
using CitizenFX.Core;
using static CitizenFX.Core.Native.API;

namespace BarberShop
{
    /// <summary>
    /// Their browse camera (UPDATE_HAIRDO_SHOP_BROWSE_CAM in hairdo_shop_core.sch), with their numbers. It looks
    /// at a fixed point by the chair (the player's head) from an offset turned by its heading; both come per
    /// shop from their data (tools/barber/build.py: the salon's own numbers, the barbers' turned to each shop by
    /// their ALIGN_SHOP_COORD / ALIGN_SHOP_HEADING). Field of view 47; in the item lists (not the main page,
    /// Makeup or Chest) it eases to 33 by 0.05 a frame on a cosine. The right stick turns it (0.05 per stick
    /// unit a frame, dead zone 32) within 150 degrees one way and 120 the other, and moves it up and down
    /// (0.0005 a unit, from -0.1 to 0.8 m); dragging with the mouse turns it 200 degrees across the screen and
    /// lifts it 2 m down the screen. Their numbers are per frame at 30 fps; here they are scaled by frame time.
    /// </summary>
    public class ShopCamera
    {
        private const float Fov = 47f, ZoomFov = 33f, ZoomStep = 0.05f;
        private const float UpperTurn = 120f, LowerTurn = 150f, MinLift = -0.1f, MaxLift = 0.8f;
        private const float StickTurn = 0.05f, StickLift = 0.0005f, DeadZone = 32f;
        private const float MouseTurn = 200f, MouseLift = 2f;
        private const int RightX = 220, RightY = 221, /* INPUT_SCRIPT_RIGHT_AXIS_X/Y: their GET_CONTROL_VALUE_OF_ANALOGUE_STICKS_UNBOUND */ CursorX = 239, CursorY = 240, CursorAccept = 237;

        private int cam;
        private Vector3 lookAt, offset;
        private float baseHeading, heading, lift, zoom;
        private bool zoomed, dragging, straightening;
        private float lastX, lastY;

        public bool Active => cam != 0;
        public float Heading => heading;
        public float Lift => lift;
        public float FovNow => cam != 0 ? GetCamFov(cam) : 0f;

        public void Start(Shop shop)
        {
            Stop();
            lookAt = new Vector3(shop.LookX, shop.LookY, shop.LookZ);
            offset = new Vector3(shop.OffX, shop.OffY, shop.OffZ);
            baseHeading = heading = shop.CamHeading;
            lift = 0f;
            zoom = 0f;
            dragging = false;
            cam = CreateCam("DEFAULT_SCRIPTED_CAMERA", true);
            SetCamFov(cam, Fov);
            Place();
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

        /// <summary>Their item lists zoom in; the main page, Makeup and Chest stay wide.</summary>
        public void Zoomed(bool on) { zoomed = on; }

        /// <summary>Ours: back on the first page the camera eases back to where it started (Joe, 2026-11-28: turned
        /// round the head in a list, it stayed turned after leaving it). The stick or a drag takes over again.</summary>
        public void Straighten() { straightening = true; }

        public void Turn(float degrees)
        {
            heading = Clamp(heading + degrees, baseHeading - LowerTurn, baseHeading + UpperTurn);
        }

        private static float Clamp(float v, float lo, float hi) => v < lo ? lo : v > hi ? hi : v;

        /// <summary>The right stick and the mouse drag. Their stick values run -128..127.</summary>
        public void Input(float dt)
        {
            if (cam == 0) return;
            float frames = dt * 30f;
            // their GET_CONTROL_VALUE_OF_ANALOGUE_STICKS_UNBOUND(..., bCheckDisabledControls): the value whether or not the control is disabled
            float x = GetDisabledControlNormal(2, RightX) * 127f, y = GetDisabledControlNormal(2, RightY) * 127f;
            if (Math.Abs(x) < DeadZone && Math.Abs(y) < DeadZone) { x = 0f; y = 0f; }
            if (IsLookInverted()) y = -y;
            if (IsInputDisabled(2))
            {
                float cx = GetControlNormal(2, CursorX), cy = GetControlNormal(2, CursorY);
                if (IsControlPressed(2, CursorAccept) || IsDisabledControlPressed(2, CursorAccept))
                {
                    if (dragging)
                    {
                        heading -= (cx - lastX) * MouseTurn;
                        lift += (cy - lastY) * MouseLift;
                    }
                    dragging = true;
                }
                else dragging = false;
                lastX = cx;
                lastY = cy;
            }
            if (x != 0f || y != 0f || dragging) straightening = false;
            heading += -x * StickTurn * frames;
            lift += y * StickLift * frames;
            heading = Clamp(heading, baseHeading - LowerTurn, baseHeading + UpperTurn);
            lift = Clamp(lift, MinLift, MaxLift);
        }

        public void Update(float dt)
        {
            if (cam == 0) return;
            float frames = dt * 30f;
            zoom = zoomed ? Math.Min(1f, zoom + ZoomStep * frames) : Math.Max(0f, zoom - ZoomStep * frames);
            float fov = zoom > 0f ? Fov + (ZoomFov - Fov) * (1f - (float)Math.Cos(zoom * Math.PI)) / 2f : Fov;  // their COSINE_INTERP_FLOAT
            SetCamFov(cam, fov);
            if (straightening)
            {
                float k = 1f - (float)Math.Pow(0.75, frames);   // a quarter of the way a frame, as their other eases
                heading += (baseHeading - heading) * k;
                lift += (0f - lift) * k;
                if (Math.Abs(heading - baseHeading) < 0.1f && Math.Abs(lift) < 0.002f) { heading = baseHeading; lift = 0f; straightening = false; }
            }
            Place();
        }

        /// <summary>Their GET_OFFSET_FROM_COORD_AND_HEADING_IN_WORLD_COORDS(look-at, heading, offset), lifted.</summary>
        private void Place()
        {
            double h = heading * Math.PI / 180.0;
            float c = (float)Math.Cos(h), s = (float)Math.Sin(h);
            var at = new Vector3(lookAt.X + offset.X * c - offset.Y * s, lookAt.Y + offset.X * s + offset.Y * c, lookAt.Z + offset.Z + lift);
            SetCamCoord(cam, at.X, at.Y, at.Z);
            PointCamAtCoord(cam, lookAt.X, lookAt.Y, lookAt.Z);
        }
    }
}
