using System;
using System.Collections.Generic;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using static CitizenFX.Core.Native.API;

namespace CarModShop
{
    /// <summary>
    /// What their code does to the car while a page is open, apart from the parts (Benny's opens the boot for
    /// the trunk and hydraulics, the bonnet for the engine bay, raises the rear for some chassis parts, and
    /// plays its lowrider audio scenes): "doors=4,5 raise=2:0.5 scenes=A,B" from the crawl. Doors open and
    /// shut with their sounds, as theirs.
    /// </summary>
    public class Pose
    {
        private readonly HashSet<int> doors = new HashSet<int>();
        private readonly Dictionary<int, float> raised = new Dictionary<int, float>();
        private readonly HashSet<string> scenes = new HashSet<string>();
        private string current = "";
        private const ulong SetRaise = 0x6587552E6995C1A3;   // SET_HYDRAULIC_SUSPENSION_RAISE_FACTOR

        public void Set(int veh, string text)
        {
            text = text ?? "";
            if (text == current || veh == 0 || !DoesEntityExist(veh)) return;
            current = text;
            var wantDoors = new HashSet<int>();
            var wantRaise = new Dictionary<int, float>();
            var wantScenes = new HashSet<string>();
            foreach (var part in text.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries))
            {
                int eq = part.IndexOf('=');
                if (eq <= 0) continue;
                string key = part.Substring(0, eq), value = part.Substring(eq + 1);
                foreach (var item in value.Split(','))
                {
                    if (key == "doors") wantDoors.Add(int.Parse(item));
                    else if (key == "scenes") wantScenes.Add(item);
                    else if (key == "raise")
                    {
                        var wf = item.Split(':');
                        wantRaise[int.Parse(wf[0])] = float.Parse(wf[1], System.Globalization.CultureInfo.InvariantCulture);
                    }
                }
            }
            foreach (int d in wantDoors)
                if (!doors.Contains(d))
                {
                    SetVehicleDoorOpen(veh, d, false, false);
                    PlaySoundFromEntity(-1, d == 4 ? "Hood_Open" : "Trunk_Open", veh, "Lowrider_Super_Mod_Garage_Sounds", false, 0);
                }
            foreach (int d in doors)
                if (!wantDoors.Contains(d))
                {
                    SetVehicleDoorShut(veh, d, false);
                    PlaySoundFromEntity(-1, d == 4 ? "Hood_Shut" : "Trunk_Shut", veh, "Lowrider_Super_Mod_Garage_Sounds", false, 0);
                }
            doors.Clear();
            doors.UnionWith(wantDoors);
            foreach (var w in raised.Keys) if (!wantRaise.ContainsKey(w)) Function.Call((Hash)SetRaise, veh, w, 0f);
            foreach (var kv in wantRaise) Function.Call((Hash)SetRaise, veh, kv.Key, kv.Value);
            raised.Clear();
            foreach (var kv in wantRaise) raised[kv.Key] = kv.Value;
            foreach (var s in scenes) if (!wantScenes.Contains(s)) StopAudioScene(s);
            foreach (var s in wantScenes) if (!scenes.Contains(s)) StartAudioScene(s);
            scenes.Clear();
            scenes.UnionWith(wantScenes);
        }

        public void Clear(int veh)
        {
            if (veh != 0 && DoesEntityExist(veh))
            {
                foreach (int d in doors) SetVehicleDoorShut(veh, d, false);
                foreach (var w in raised.Keys) Function.Call((Hash)SetRaise, veh, w, 0f);
            }
            foreach (var s in scenes) StopAudioScene(s);
            doors.Clear();
            raised.Clear();
            scenes.Clear();
            current = "";
        }
    }
}
