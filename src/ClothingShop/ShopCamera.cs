using System;
using CitizenFX.Core;
using static CitizenFX.Core.Native.API;

namespace ClothingShop
{
    /// <summary>
    /// Third-person camera in front of the frozen ped. Each menu picks a framing (full body, head, feet…);
    /// the camera glides to it, and Q/E (LB/RB) orbit around the ped. One camera for the whole session,
    /// moved every frame, so there is no camera swapping and nothing to clean up but one handle.
    /// </summary>
    public class ShopCamera
    {
        public enum Shot { Full, Head, Upper, Lower, Feet, Wrists }

        // (camera offset from the ped, point looked at), in the ped's own frame (y = forward, z = up).
        private static Vector3[] Frame(Shot shot)
        {
            switch (shot)
            {
                case Shot.Head: return new[] { new Vector3(0f, 0.95f, 0.68f), new Vector3(0f, 0f, 0.64f) };
                case Shot.Upper: return new[] { new Vector3(0f, 1.55f, 0.45f), new Vector3(0f, 0f, 0.3f) };
                case Shot.Lower: return new[] { new Vector3(0f, 1.7f, -0.25f), new Vector3(0f, 0f, -0.45f) };
                case Shot.Feet: return new[] { new Vector3(0f, 1.45f, -0.4f), new Vector3(0f, 0f, -0.8f) };
                case Shot.Wrists: return new[] { new Vector3(0f, 1.35f, 0.05f), new Vector3(0f, 0f, -0.1f) }; // both wrists: watches left, bracelets right
                default: return new[] { new Vector3(0f, 2.8f, 0.3f), new Vector3(0f, 0f, 0f) };
            }
        }

        private const int RotateLeft = 205, RotateRight = 206; // INPUT_FRONTEND_LB / RB (Q / E)
        private const float OrbitSpeed = 90f;                  // degrees per second
        private const float MaxOrbit = 160f;

        private int cam = -1;
        private Shot shot = Shot.Full;
        private float orbit;
        private Vector3 pos, look;

        public Shot Current => shot;

        public void Start(int ped, Shot initial)
        {
            Stop();
            shot = initial;
            orbit = 0f;
            Target(ped, out pos, out look);
            cam = CreateCamWithParams("DEFAULT_SCRIPTED_CAMERA", pos.X, pos.Y, pos.Z, 0f, 0f, 0f, 45f, false, 0);
            PointCamAtCoord(cam, look.X, look.Y, look.Z);
            SetCamActive(cam, true);
            RenderScriptCams(true, false, 0, true, false);
        }

        public void Stop()
        {
            if (cam == -1) return;
            RenderScriptCams(false, false, 0, true, false);
            SetCamActive(cam, false);
            DestroyCam(cam, false);
            cam = -1;
        }

        /// <summary>A new framing starts from the front again: turned round the head with Q/E, the camera came out
        /// of the head view still turned (Joe, 2026-11-28: "the head is still turned"). It glides back with the
        /// framing (Update's ease).</summary>
        public void SetShot(Shot next)
        {
            if (next != shot) orbit = 0f;
            shot = next;
        }

        private void Target(int ped, out Vector3 camPos, out Vector3 lookAt)
        {
            var f = Frame(shot);
            double r = orbit * Math.PI / 180.0;
            float c = (float)Math.Cos(r), s = (float)Math.Sin(r);
            var o = f[0];
            camPos = GetOffsetFromEntityInWorldCoords(ped, o.X * c - o.Y * s, o.X * s + o.Y * c, o.Z);
            lookAt = GetOffsetFromEntityInWorldCoords(ped, f[1].X, f[1].Y, f[1].Z);
        }

        /// <summary>Call every frame while the menu is open.</summary>
        public void Update(int ped)
        {
            if (cam == -1) return;
            float dt = GetFrameTime();
            bool left = IsDisabledControlPressed(0, RotateLeft), right = IsDisabledControlPressed(0, RotateRight);
            if (left && !right) orbit = Math.Min(MaxOrbit, orbit + OrbitSpeed * dt);
            else if (right && !left) orbit = Math.Max(-MaxOrbit, orbit - OrbitSpeed * dt);

            Vector3 camPos, lookAt;
            Target(ped, out camPos, out lookAt);
            camPos = Clear(ped, lookAt, camPos);
            float k = 1f - (float)Math.Exp(-dt * 6.0);
            pos = Vector3.Lerp(pos, camPos, k);
            look = Vector3.Lerp(look, lookAt, k);
            SetCamCoord(cam, pos.X, pos.Y, pos.Z);
            PointCamAtCoord(cam, look.X, look.Y, look.Z);
        }

        public string Describe() => shot + " orbit=" + orbit.ToString("0");

        /// <summary>
        /// The camera stops 0.3 m short of a wall or object between the ped and where it wants to be (feedback
        /// 2026-11-17: turning the camera in the apartment wardrobe put it through the wall).
        /// </summary>
        private static Vector3 Clear(int ped, Vector3 from, Vector3 to)
        {
            int test = StartExpensiveSynchronousShapeTestLosProbe(from.X, from.Y, from.Z, to.X, to.Y, to.Z, 1 | 16, ped, 4);
            bool hit = false;
            Vector3 end = Vector3.Zero, normal = Vector3.Zero;
            int entity = 0;
            GetShapeTestResult(test, ref hit, ref end, ref normal, ref entity);
            if (!hit) return to;
            var dir = to - from;
            float len = dir.Length();
            if (len < 0.01f) return to;
            dir /= len;
            float keep = Math.Max(0.35f, Vector3.Distance(from, end) - 0.3f);
            return from + dir * keep;
        }
    }
}
