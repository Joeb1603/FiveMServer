-- M0 probe for the heists: does the game ship Rockstar's heist mission files offline?
-- DATAFILE_LOAD_OFFLINE_UGC(contentId, slot) loads a file the game keeps locally (update.rpf data/ugc)
-- by its content ID. Controls first: "RockstarPlaylists" (FMMC_Cloud_loader.sch:57511) and the club DJ
-- file "dj_solomun" through the additional-data-file slot (net_club_music.sch:604), both shipped.
-- Then every heist mission ID in the source (root content IDs and the IDs in their comments).
-- Natives by the game's own hashes (Rockstar's source numbers them differently).
local LOAD      = 0xC5238C011AF405E4 -- DATAFILE_LOAD_OFFLINE_UGC(const char*, int slot) -> BOOL
local GET_DICT  = 0x906B778CA1DC72B6 -- DATAFILE_GET_FILE_DICT(int slot) -> DATAFILE_DICT
local DELETE    = 0x9AB9C1CFC8862DFB -- DATAFILE_DELETE(int slot)
local LOAD_ADD  = 0xA6EEF01087181EDD -- DATAFILE_LOAD_OFFLINE_UGC_FOR_ADDITIONAL_DATA_FILE(int slot, const char*) -> BOOL
local DICT_ADD  = 0xDBF860CF1DB8E599 -- DATAFILE_GET_FILE_DICT_FOR_ADDITIONAL_DATA_FILE(int slot) -> DATAFILE_DICT
local DEL_ADD   = 0x6AD0BD5E087866CB -- DATAFILE_DELETE_FOR_ADDITIONAL_DATA_FILE(int slot)
local GET_TYPE  = 0x031C55ED33227371 -- DATADICT_GET_TYPE(dict, const char*) -> 0 none,1 bool,2 int,3 float,4 string,5 vec3,6 dict,7 array

local function types(dict, keys)
    local t = {}
    if not dict or dict == 0 then return t end
    for _, k in ipairs(keys) do
        local ty = Citizen.InvokeNative(GET_TYPE, dict, k, Citizen.ResultAsInteger())
        if ty and ty ~= 0 then t[k] = ty end
    end
    return t
end

local out = { controls = {}, missions = {} }

-- Control 1: the playlists file, main slot.
do
    local ok = Citizen.InvokeNative(LOAD, 'RockstarPlaylists', 0, Citizen.ResultAsInteger())
    local dict = ok == 1 and Citizen.InvokeNative(GET_DICT, 0, Citizen.ResultAsLong()) or 0
    out.controls.RockstarPlaylists = { loaded = ok, dict = dict,
        types = types(dict, { 'playlists', 'playlist', 'pl', 'mission', 'meta', 'data', 'list', 'cnt', 'count', 'debugOnlyVersion' }) }
    Citizen.InvokeNative(DELETE, 0)
end

-- Control 2: a club DJ file, additional slot 0.
do
    local ok = Citizen.InvokeNative(LOAD_ADD, 0, 'dj_solomun', Citizen.ResultAsInteger())
    local dict = ok == 1 and Citizen.InvokeNative(DICT_ADD, 0, Citizen.ResultAsLong()) or 0
    out.controls.dj_solomun = { loaded = ok, dict = dict,
        types = types(dict, { 'audio', 'tracks', 'mix', 'data', 'meta', 'mission', 'debugOnlyVersion' }) }
    Citizen.InvokeNative(DEL_ADD, 0)
end

-- The heist missions (IDS is a list of content IDs, given as a prefix: IDS={...}).
for _, id in ipairs(IDS or {}) do
    local ok = Citizen.InvokeNative(LOAD, id, 0, Citizen.ResultAsInteger())
    local row = { loaded = ok }
    if ok == 1 then
        local dict = Citizen.InvokeNative(GET_DICT, 0, Citizen.ResultAsLong())
        row.dict = dict
        row.types = types(dict, { 'mission', 'meta', 'debugOnlyVersion' })
    end
    Citizen.InvokeNative(DELETE, 0)
    out.missions[id] = row
end

return out
