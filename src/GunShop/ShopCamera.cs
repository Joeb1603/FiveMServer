using System;
using CitizenFX.Core;
using static CitizenFX.Core.Native.API;

namespace GunShop
{
    /// <summary>
    /// The browsing camera: one scripted camera that glides to the position, rotation and field of view
    /// the current hook asks for, the way Rockstar's shop does (a fifth of the remaining way per frame at
    /// 30 fps, made frame-rate independent here).
    /// </summary>
    public class ShopCamera
    {
        private const float Ease = 0.2f;

        private int cam = -1;
        private Vector3 pos, rot, targetPos, targetRot;
        private float fov, targetFov;

        public bool Active => cam != -1;

        public void Start(Vector3 position, Vector3 rotation, float fieldOfView)
        {
            Stop();
            pos = targetPos = position;
            rot = targetRot = rotation;
            fov = targetFov = fieldOfView;
            cam = CreateCamWithParams("DEFAULT_SCRIPTED_CAMERA", pos.X, pos.Y, pos.Z, rot.X, rot.Y, rot.Z, fov, false, 2);
            SetCamActive(cam, true);
            RenderScriptCams(true, false, 0, true, false);
        }

        public void Target(Vector3 position, Vector3 rotation, float fieldOfView)
        {
            targetPos = position;
            targetRot = rotation;
            targetFov = fieldOfView;
        }

        /// <summary>How much of the remaining way to cover this frame for a per-frame share at 30 fps.</summary>
        public static float Share(float perFrame, float dt) => 1f - (float)Math.Pow(1f - perFrame, Math.Max(0f, dt) * 30f);

        public static float Wrap(float degrees)
        {
            while (degrees > 180f) degrees -= 360f;
            while (degrees < -180f) degrees += 360f;
            return degrees;
        }

        public void Update(float dt)
        {
            if (cam == -1) return;
            float k = Share(Ease, dt);
            pos += (targetPos - pos) * k;
            rot.X += (targetRot.X - rot.X) * k;
            rot.Y += (targetRot.Y - rot.Y) * k;
            rot.Z += Wrap(targetRot.Z - rot.Z) * k;
            fov += (targetFov - fov) * k;
            SetCamCoord(cam, pos.X, pos.Y, pos.Z);
            SetCamRot(cam, rot.X, rot.Y, rot.Z, 2);
            SetCamFov(cam, fov);
        }

        public void Stop()
        {
            if (cam == -1) return;
            RenderScriptCams(false, false, 0, true, false);
            SetCamActive(cam, false);
            DestroyCam(cam, false);
            cam = -1;
        }
    }
}
