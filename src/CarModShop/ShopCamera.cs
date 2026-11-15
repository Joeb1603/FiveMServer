using System;
using CitizenFX.Core;
using static CitizenFX.Core.Native.API;

namespace CarModShop
{
    /// <summary>
    /// Rockstar's car mod camera: it orbits the car. Their numbers for each page (from the crawl): the
    /// angle round the car counted from its heading, the height above the ground under the car, the
    /// distance (their fMaxHRadius), and an offset of the point it looks at. Q/E (LB/RB) add to the angle.
    /// Eased like theirs, so moving between pages swings round the car.
    /// </summary>
    public class ShopCamera
    {
        private int cam;
        private float angle, height, radius = 4.9225f;
        private float targetAngle, targetHeight, targetRadius = 4.9225f;
        private Vector3 look, targetLook;
        private float orbit;

        public bool Active => cam != 0;

        public void Start(int veh)
        {
            Stop();
            cam = CreateCam("DEFAULT_SCRIPTED_CAMERA", true);
            SetCamFov(cam, 50f);
            angle = targetAngle;
            height = targetHeight;
            radius = targetRadius;
            look = targetLook;
            orbit = 0f;
            Place(veh);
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

        /// <summary>Aim for a page (or a row on it): their side and angle, height, distance and look offset.</summary>
        public void Target(string cam, float angleDeg, float heightAboveGround, float distance, Vector3 lookOffset, float minZ, float maxZ)
        {
            targetAngle = Side(cam) + angleDeg;
            targetHeight = Math.Max(minZ, Math.Min(maxZ, heightAboveGround));
            targetRadius = distance > 0.5f ? distance : 4.9225f;
            targetLook = lookOffset;
        }

        public void Orbit(float degrees) => orbit = (orbit + degrees) % 360f;

        public void Update(int veh, float dt)
        {
            if (cam == 0 || !DoesEntityExist(veh)) return;
            float k = 1f - (float)Math.Pow(0.0005, dt); // about 9/10 of the way in a quarter of a second
            angle += Delta(angle, targetAngle) * k;
            height += (targetHeight - height) * k;
            radius += (targetRadius - radius) * k;
            look += (targetLook - look) * k;
            Place(veh);
        }

        private static float Delta(float from, float to)
        {
            float d = (to - from) % 360f;
            if (d > 180f) d -= 360f;
            if (d < -180f) d += 360f;
            return d;
        }

        private void Place(int veh)
        {
            Vector3 car = GetEntityCoords(veh, true);
            float ground = car.Z - GetEntityHeightAboveGround(veh);
            float heading = GetEntityHeading(veh) + angle + orbit;
            double rad = heading * Math.PI / 180.0;
            // Their GET_OFFSET_FROM_COORD_AND_HEADING_IN_WORLD_COORDS(car, heading, <<0, radius, 0>>).
            var pos = new Vector3(car.X - radius * (float)Math.Sin(rad), car.Y + radius * (float)Math.Cos(rad), ground + height);
            SetCamCoord(cam, pos.X, pos.Y, pos.Z);
            Vector3 at = GetOffsetFromEntityInWorldCoords(veh, look.X, look.Y, look.Z);
            PointCamAtCoord(cam, at.X, at.Y, at.Z);
        }
    }
}
