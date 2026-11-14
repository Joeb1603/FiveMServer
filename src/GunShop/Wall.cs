using System;
using System.Collections.Generic;
using System.Linq;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using static CitizenFX.Core.Native.API;

namespace GunShop
{
    /// <summary>
    /// The guns on the wall while someone browses. As Rockstar's shop does it: the map's own wall props
    /// are hidden, a backboard and grenade cabinet take their place, and every hook gets a real weapon
    /// object (a plain prop for armour, the parachute and a few blades). The picked one glides out from
    /// its hook, bobs, and can be turned; the others ease back. Everything is local to this player and
    /// is undone in Stop().
    /// </summary>
    public class Wall
    {
        private class Display
        {
            public Slot Slot;
            public int Entity;
            public bool Created, Requested, Moving, Dirty;
            public Vector3 Pos, Rot;          // where it is now (without the bob)
            public uint Variant;              // the finish model the object was made with (0: the plain weapon)
            public readonly HashSet<uint> Parts = new HashSet<uint>(); // attachments on the object now
            public List<Part> Wanted = new List<Part>();
            public int Tint = -1, WantedTint;
            public bool IsWeapon => Slot.Weapon.Prop == null;
        }

        // Their easing: share of the remaining way covered per frame at 30 fps.
        private const float EaseOut = 0.25f, EaseBackPos = 0.35f, EaseBackRot = 0.3f;
        private const float BobHeight = 0.003f, SmallBobHeight = 0.001f;
        private const int CreatedPerFrame = 4;

        private readonly List<Display> displays = new List<Display>();
        private readonly Dictionary<int, Display> byId = new Dictionary<int, Display>();
        private readonly List<Hide> hidden = new List<Hide>();
        private readonly List<int> props = new List<int>();
        private readonly List<Prop> pendingProps = new List<Prop>();
        private int bobStart;
        private Display lastSelected;

        public bool Active { get; private set; }

        private static uint Hash(string name) => (uint)GetHashKey(name);
        private static bool IsArmourProp(string model) => model.StartsWith("prop_armour") || model.StartsWith("prop_bodyarmour");

        // =================================================================================================
        // Starting and stopping
        // =================================================================================================

        public void Start(Shop shop, int locate, Owned owned)
        {
            Stop();
            Active = true;
            bool armour = shop.Locates[locate].Kind == "armour";
            foreach (var hide in shop.Hides)
            {
                if (IsArmourProp(hide.Model) != armour) continue; // each counter hides only what it replaces
                // "Excluding script objects": our own props of the same model at the same spot must stay.
                CreateModelHideExcludingScriptObjects(hide.Pos.X, hide.Pos.Y, hide.Pos.Z, hide.Radius, Hash(hide.Model), true);
                hidden.Add(hide);
            }
            if (!armour) pendingProps.AddRange(shop.Props);
            foreach (var slot in shop.Slots.Values.Where(s => s.Locate == locate).OrderBy(s => s.Id))
            {
                var d = new Display { Slot = slot, Pos = slot.Pos, Rot = slot.Rot };
                displays.Add(d);
                byId[slot.Id] = d;
            }
            Refresh(owned);
        }

        public void Stop()
        {
            if (!Active) return;
            Active = false;
            foreach (var d in displays)
            {
                Remove(d);
                if (d.Requested && d.IsWeapon) RemoveWeaponAsset(d.Slot.Weapon.Hash);
            }
            foreach (int prop in props)
            {
                int handle = prop;
                if (DoesEntityExist(handle)) DeleteEntity(ref handle);
            }
            // (The SDK's RemoveModelHide takes whole numbers by mistake, so the native is called directly.)
            foreach (var hide in hidden)
                Function.Call(CitizenFX.Core.Native.Hash.REMOVE_MODEL_HIDE, hide.Pos.X, hide.Pos.Y, hide.Pos.Z, hide.Radius, Hash(hide.Model), false);
            displays.Clear();
            byId.Clear();
            props.Clear();
            pendingProps.Clear();
            hidden.Clear();
            lastSelected = null;
        }

        private static void Remove(Display d)
        {
            if (!d.Created) return;
            int handle = d.Entity;
            if (DoesEntityExist(handle)) DeleteEntity(ref handle);
            d.Created = false;
            d.Parts.Clear();
            d.Tint = -1;
        }

        // =================================================================================================
        // What each gun shows
        // =================================================================================================

        /// <summary>Every gun shows what the player has on it (the standard parts if they don't own it).</summary>
        public void Refresh(Owned owned)
        {
            foreach (var d in displays) Show(d.Slot, owned.Equipped(d.Slot.Weapon), owned.TintOf(d.Slot.Weapon));
        }

        /// <summary>Makes one gun show these parts and this tint (a preview, or what is really on it).</summary>
        public void Show(Slot slot, List<Part> parts, int tint)
        {
            Display d;
            if (!byId.TryGetValue(slot.Id, out d)) return;
            d.Wanted = parts;
            d.WantedTint = tint;
            d.Dirty = true;
        }

        public bool IsCreated(Slot slot)
        {
            Display d;
            return byId.TryGetValue(slot.Id, out d) && d.Created;
        }

        public int CreatedCount => displays.Count(d => d.Created);
        public int Count => displays.Count;

        public Vector3 PositionOf(Slot slot)
        {
            Display d;
            return byId.TryGetValue(slot.Id, out d) ? d.Pos : slot.Pos;
        }

        private static uint FinishModel(Display d)
        {
            foreach (var p in d.Wanted)
                if (p.IsFinish) return (uint)GetWeaponComponentTypeModel(p.Hash);
            return 0;
        }

        // =================================================================================================
        // Every frame
        // =================================================================================================

        /// <param name="selected">the hook that is picked (null: none)</param>
        /// <param name="turn">how far the player has turned the picked gun (pitch, 0, yaw in degrees)</param>
        public void Update(float dt, Slot selected, Vector3 turn)
        {
            if (!Active) return;
            CreatePending();
            Display sel = null;
            if (selected != null) byId.TryGetValue(selected.Id, out sel);
            if (sel != lastSelected)
            {
                lastSelected = sel;
                bobStart = GetGameTimer();
            }
            foreach (var d in displays)
            {
                if (!d.Created) continue;
                if (d.Dirty) Sync(d);
                if (d.Created) Move(d, d == sel, dt, turn);
            }
        }

        private void CreatePending()
        {
            for (int i = pendingProps.Count - 1; i >= 0; i--)
            {
                var prop = pendingProps[i];
                uint model = Hash(prop.Model);
                if (!IsModelInCdimage(model)) { pendingProps.RemoveAt(i); continue; }
                RequestModel(model);
                if (!HasModelLoaded(model)) continue;
                int entity = CreateObjectNoOffset(model, prop.Pos.X, prop.Pos.Y, prop.Pos.Z, false, false, false);
                SetEntityRotation(entity, prop.Rot.X, prop.Rot.Y, prop.Rot.Z, 2, true);
                FreezeEntityPosition(entity, true);
                SetEntityCollision(entity, false, false);
                SetModelAsNoLongerNeeded(model);
                props.Add(entity);
                pendingProps.RemoveAt(i);
            }
            int made = 0;
            foreach (var d in displays)
            {
                if (d.Created) continue;
                var w = d.Slot.Weapon;
                if (d.IsWeapon)
                {
                    if (!d.Requested) { RequestWeaponAsset(w.Hash, 31, 0); d.Requested = true; d.Variant = FinishModel(d); }
                    if (d.Variant != 0) RequestModel(d.Variant);
                    if (!HasWeaponAssetLoaded(w.Hash) || (d.Variant != 0 && !HasModelLoaded(d.Variant))) continue;
                    d.Entity = CreateWeaponObject(w.Hash, 1, d.Pos.X, d.Pos.Y, d.Pos.Z, true, 1f, (int)d.Variant);
                    if (d.Variant != 0) SetModelAsNoLongerNeeded(d.Variant);
                }
                else
                {
                    uint model = Hash(w.Prop);
                    d.Requested = true;
                    RequestModel(model);
                    if (!HasModelLoaded(model)) continue;
                    d.Entity = CreateObjectNoOffset(model, d.Pos.X, d.Pos.Y, d.Pos.Z, false, false, false);
                    SetModelAsNoLongerNeeded(model);
                }
                if (!DoesEntityExist(d.Entity)) continue;
                SetEntityCoordsNoOffset(d.Entity, d.Pos.X, d.Pos.Y, d.Pos.Z, false, false, false);
                SetEntityRotation(d.Entity, d.Rot.X, d.Rot.Y, d.Rot.Z, 2, true);
                FreezeEntityPosition(d.Entity, true);
                SetEntityCollision(d.Entity, false, false);
                SetEntityInvincible(d.Entity, true);
                d.Created = true;
                d.Dirty = true;
                d.Parts.Clear();
                d.Tint = -1;
                if (++made >= CreatedPerFrame) break;
            }
        }

        /// <summary>Brings the object's attachments and tint in line with what it should show. An
        /// engraved or gilded finish is its own model, so the object is made again for it.</summary>
        private void Sync(Display d)
        {
            if (!d.IsWeapon) { d.Dirty = false; return; }
            uint variant = FinishModel(d);
            if (variant != d.Variant)
            {
                Remove(d);
                d.Variant = variant;
                return; // made again next frame, where it is now
            }
            var wanted = new HashSet<uint>(d.Wanted.Select(p => p.Hash));
            foreach (uint hash in d.Parts.ToList())
            {
                if (wanted.Contains(hash)) continue;
                RemoveWeaponComponentFromWeaponObject(d.Entity, unchecked((int)hash));
                d.Parts.Remove(hash);
            }
            bool waiting = false;
            foreach (var part in d.Wanted)
            {
                if (d.Parts.Contains(part.Hash)) continue;
                uint model = (uint)GetWeaponComponentTypeModel(part.Hash);
                if (model != 0 && !HasModelLoaded(model))
                {
                    RequestModel(model);
                    waiting = true;
                    continue;
                }
                GiveWeaponComponentToWeaponObject(d.Entity, part.Hash);
                if (model != 0) SetModelAsNoLongerNeeded(model);
                d.Parts.Add(part.Hash);
            }
            if (d.Tint != d.WantedTint)
            {
                SetWeaponObjectTintIndex(d.Entity, d.WantedTint);
                d.Tint = d.WantedTint;
            }
            d.Dirty = waiting;
        }

        private static Vector3 Turned(Vector3 offset, float heading)
        {
            double r = heading * Math.PI / 180.0;
            float cos = (float)Math.Cos(r), sin = (float)Math.Sin(r);
            return new Vector3(offset.X * cos - offset.Y * sin, offset.X * sin + offset.Y * cos, offset.Z);
        }

        private void Move(Display d, bool selected, float dt, Vector3 turn)
        {
            var slot = d.Slot;
            float bob = 0f;
            if (selected)
            {
                var intended = slot.Pos + Turned(slot.SelPos, slot.Rot.Z);
                float k = ShopCamera.Share(EaseOut, dt);
                d.Pos += (intended - d.Pos) * k;
                if (Math.Abs(d.Pos.X - intended.X) < 0.01f && Math.Abs(d.Pos.Y - intended.Y) < 0.01f)
                {
                    bool small = slot.Weapon.Key == "WEAPON_KNUCKLE" || slot.Weapon.Key == "WEAPON_SWITCHBLADE";
                    double degrees = (GetGameTimer() - bobStart) / 8.0;
                    bob = (float)Math.Sin(degrees * Math.PI / 180.0) * (small ? SmallBobHeight : BobHeight);
                }
                d.Rot += (slot.Rot + slot.SelRot + turn - d.Rot) * k;
                d.Moving = true;
            }
            else if (d.Moving)
            {
                d.Pos += (slot.Pos - d.Pos) * ShopCamera.Share(EaseBackPos, dt);
                d.Rot += (slot.Rot - d.Rot) * ShopCamera.Share(EaseBackRot, dt);
                if ((d.Pos - slot.Pos).Length() < 0.002f && (d.Rot - slot.Rot).Length() < 0.1f)
                {
                    d.Pos = slot.Pos;
                    d.Rot = slot.Rot;
                    d.Moving = false;
                }
            }
            else return;
            SetEntityCoordsNoOffset(d.Entity, d.Pos.X, d.Pos.Y, d.Pos.Z + bob, false, false, false);
            SetEntityRotation(d.Entity, d.Rot.X, d.Rot.Y, d.Rot.Z, 2, true);
        }
    }
}
