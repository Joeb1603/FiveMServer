-- Which masks leave the face open, so the clerks don't mind them (client/walkin.lua). Every other thing in the mask slot
-- covers it. By eye, from photos of all of them on both characters (build 3889, 2026-12-25; how to take them again after
-- a game update: tools/robbery/CLAUDE.md, "How you walk in"). Rockstar's own rule counts everything but the plain eye
-- masks as closed. Helmets go by the game's own tags; the base game's have none, so its two full-face ones are here
-- (Rockstar's IS_ITEM_A_FULL_FACE_HELMET).

local function set(list)
    local out = {}
    for _, n in ipairs(list) do out[n] = true end
    return out
end

local HELMETS = set({ 16, 18 })

Rob.faces = {
    [joaat('mp_m_freemode_01')] = { helmets = HELMETS, open = set({
        11, 148,                    -- eye masks
        27, 109,                    -- flight caps
        114, 122,                   -- a scarf round the head, a hood
        145, 242,                   -- the Cluckin' Bell and turkey hoods, with the face showing
        200, 226, 227, 232,         -- beards, a feather collar
        248,                        -- a headset
        120,                        -- the hair-shrinker worn under a hat (pd_clothing)
        73, 121, 221, 222, 224, 228, 231, 243,      -- nothing to see
    }) },
    [joaat('mp_f_freemode_01')] = { helmets = HELMETS, open = set({
        11, 148, 27, 109, 114, 122, 145, 243, 201, 227, 228, 233, 249, 120,
        73, 121, 190, 222, 223, 225, 229, 232, 244,
    }) },
}
