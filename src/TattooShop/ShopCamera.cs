using System;
using CitizenFX.Core;
using static CitizenFX.Core.Native.API;

namespace TattooShop
{
    /// <summary>
    /// Their browse camera (UPDATE_TATTOO_BROWSE_CAM in tattoo_shop.sc), with their numbers. One camera
    /// orbits the clone: it stands at an offset of (-0.1, 1.3129, 0.5072) from the clone, turned by the
    /// camera's heading, and looks at the clone 0.25 m above its middle; for the legs both drop by 0.8058.
    /// A tattoo's side turns the camera to the clone's heading minus 0 (front), 190 (back), 310 (left) or
    /// 70 (right) on a cosine ease of 0.05 a frame. The player turns it with the right stick (0.05 per stick
    /// unit a frame, dead zone 32) or by dragging the cursor (400 degrees across the screen), except while
    /// it turns by itself. Zoom (LT held on a pad, Left Shift toggles on a keyboard) eases the field of view
    /// from 52 to 34 (torso), 36 (arms), 38 (legs) or 30 (head, also 0.07 m higher). Their numbers are per
    /// frame at 30 fps; here they are scaled by the frame time.
    /// </summary>
    public class ShopCamera
    {
        private const float Fov = 52f, NearClip = 0.7f;
        private static readonly Vector3 Offset = new Vector3(-0.1f, 1.3129f, 0.5072f);
        private const float LegDrop = 0.8058f, LookUp = 0.25f;
        private const float HeadZoomCamUp = 0.5f, HeadZoomLookUp = 0.72f - LookUp, HeadZoomFov = 26f;   // ours (theirs: 0.07 both, FOV 30)
        private const int RightX = 220 /* INPUT_SCRIPT_RIGHT_AXIS_X */, CursorX = 239, CursorAccept = 237;
        private const int ZoomPad = 207 /* FRONTEND_LT */, ZoomKey = 209 /* FRONTEND_LS: Left Shift */;

        private int cam;
        private Vector3 origin;           // the clone's position when browsing started (their vStoredPlayerCoords)
        private float heading;            // the clone's heading
        private float rot;                // the camera's heading (their vRot.z)
        private float turnFrom, turnTo, turnAlpha = 1f;    // their fCamRotAlpha: 1 = settled
        private string side = "front";
        private string zone = "torso";    // torso, head, arms, legs
        private float camZ;
        private Vector3 look;
        private float zoom;               // their fCamZoomAlpha
        private bool zoomToggle, dragging;
        private float lastCursorX;

        public bool Active => cam != 0;
        public string Side => side;
        public bool Turning => turnAlpha < 1f;
        public float Heading => rot;

        public void Start(Vector3 at, float pedHeading)
        {
            Stop();
            origin = at;
            heading = pedHeading;
            rot = heading;
            turnAlpha = 1f;
            side = "front";
            zoom = 0f;
            zoomToggle = dragging = false;
            cam = CreateCam("DEFAULT_SCRIPTED_CAMERA", true);
            SetCamFov(cam, Fov);
            SetCamNearClip(cam, NearClip);
            var target = Target();
            camZ = target.Z;
            look = LookTarget();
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

        /// <summary>The body part being browsed: "torso", "head", "arms" or "legs" (their zone).</summary>
        public void Zone(string name) { zone = name ?? "torso"; }

        private static float SideOffset(string name)
        {
            switch (name)
            {
                case "back": return 190f;
                case "left": return 310f;
                case "right": return 70f;
                default: return 0f;
            }
        }

        /// <summary>Turns to the side a tattoo is on ("none": stays where it is, as theirs for a facing it
        /// has no turn for). The same side again brings a camera the player turned away back round.</summary>
        public void Face(string name)
        {
            if (cam == 0 || string.IsNullOrEmpty(name) || name == "none" || name == "-") return;
            float to = heading - SideOffset(name);
            if (name == side && Math.Abs(Delta(rot, to)) < 1f) return;
            side = name;
            turnFrom = rot;
            turnTo = to;
            turnAlpha = 0f;
        }

        /// <summary>Dev: turn by so many degrees, as the stick or a drag would.</summary>
        public void Turn(float degrees) { if (!Turning) rot += degrees; }

        public void SetZoom(bool on) { zoomToggle = on; }

        public void Input(float dt)
        {
            if (cam == 0) return;
            float frames = dt * 30f;
            bool keyboard = IsInputDisabled(2);
            if (keyboard)
            {
                SetMouseCursorActiveThisFrame();
                float x = GetDisabledControlNormal(2, CursorX);
                if (IsDisabledControlPressed(2, CursorAccept))
                {
                    SetMouseCursorSprite(4);
                    if (dragging && !Turning && Math.Abs(x - lastCursorX) < 0.33f) rot -= (x - lastCursorX) * 400f;
                    dragging = true;
                }
                else
                {
                    SetMouseCursorSprite(3);
                    dragging = false;
                }
                lastCursorX = x;
                // Left Shift, or Page Down: the button hint shows the zoom control's keyboard key (Page Down), which
                // used to do nothing (2026-11-18)
                if (IsDisabledControlJustReleased(2, ZoomKey) || IsControlJustReleased(2, ZoomKey)
                    || IsDisabledControlJustReleased(2, ZoomPad) || IsControlJustReleased(2, ZoomPad)) zoomToggle = !zoomToggle;
            }
            else
            {
                dragging = false;
                float sx = -GetDisabledControlNormal(2, RightX) * 128f;
                if (!Turning && Math.Abs(sx) >= 32f) rot += sx * 0.05f * frames;
            }
            bool zoomIn = zoomToggle || (!keyboard && IsDisabledControlPressed(2, ZoomPad));
            zoom = zoomIn ? Math.Min(1f, zoom + 0.05f * frames) : Math.Max(0f, zoom - 0.05f * frames);
        }

        public void Update(float dt)
        {
            if (cam == 0) return;
            float frames = dt * 30f;
            if (Turning)
            {
                turnAlpha = Math.Min(1f, turnAlpha + 0.05f * frames);
                rot = turnAlpha >= 1f ? turnTo : CosineAngle(turnFrom, turnTo, turnAlpha);
            }
            float k = 1f - (float)Math.Pow(0.75, frames);       // their 0.25 of the way a frame
            camZ += (Target().Z - camZ) * k;
            look += (LookTarget() - look) * k;
            Place();
        }

        private Vector3 Target()
        {
            var offset = Offset;
            if (zone == "legs") offset.Z -= LegDrop;
            double r = rot * Math.PI / 180.0;
            float cos = (float)Math.Cos(r), sin = (float)Math.Sin(r);
            return new Vector3(origin.X + offset.X * cos - offset.Y * sin, origin.Y + offset.X * sin + offset.Y * cos, origin.Z + offset.Z);
        }

        private Vector3 LookTarget()
        {
            var at = origin + new Vector3(0f, 0f, LookUp);
            if (zone == "legs") at.Z -= LegDrop;
            return at;
        }

        private void Place()
        {
            var target = Target();
            var pos = new Vector3(target.X, target.Y, camZ);
            var lookAt = look;
            float fov = Fov;
            if (zoom > 0f)
            {
                float zoomed = zone == "legs" ? 38f : zone == "arms" ? 36f : zone == "head" ? HeadZoomFov : 34f;
                if (zone == "head")
                {
                    // Theirs lifts the shot only HeadZoomUp (0.07 m) from 0.25 m above the middle: zoomed in, the
                    // head tattoos were framed on the chest (feedback 2026-11-17). Ours: the shot goes up to the
                    // head (0.72 m above the middle), the camera 0.5 m with it, a little closer in (FOV 26).
                    pos.Z = Cosine(pos.Z, pos.Z + HeadZoomCamUp, zoom);
                    lookAt.Z = Cosine(lookAt.Z, lookAt.Z + HeadZoomLookUp, zoom);
                }
                fov = Cosine(Fov, zoomed, zoom);
            }
            SetCamCoord(cam, pos.X, pos.Y, pos.Z);
            SetCamFov(cam, fov);
            PointCamAtCoord(cam, lookAt.X, lookAt.Y, lookAt.Z);
            SetCamNearClip(cam, NearClip);
        }

        /// <summary>Their COSINE_INTERP_FLOAT.</summary>
        private static float Cosine(float a, float b, float alpha)
        {
            float a2 = (float)((1.0 - Math.Cos(alpha * Math.PI)) * 0.5);
            return a * (1f - a2) + b * a2;
        }

        /// <summary>Their COSINE_INTERP_TATTOO_FLOAT: the same, the short way round.</summary>
        private static float CosineAngle(float from, float to, float alpha)
        {
            from = ((from % 360f) + 360f) % 360f;
            to = ((to % 360f) + 360f) % 360f;
            if (to > from + 180f) to -= 360f; else if (to < from - 180f) to += 360f;
            return Cosine(from, to, alpha);
        }

        private static float Delta(float from, float to)
        {
            float d = (to - from) % 360f;
            if (d > 180f) d -= 360f;
            if (d < -180f) d += 360f;
            return d;
        }
    }
}
