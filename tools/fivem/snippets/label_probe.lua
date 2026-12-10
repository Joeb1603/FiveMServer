-- Is a text label in the game's text? For each label in LABELS (default: the taxi skip's), DoesTextLabelExist and
-- GetLabelText (by name and by hash), and the same after loading each additional text block in BLOCKS into a
-- spare slot. Prefix LABELS={'A','B'} BLOCKS={'X'} SLOT=19.
local labels = LABELS or { 'TXS_IB_SKIP', 'TXS_HT_SKIP_IF', 'TXS_HT_SKIP_IFM', 'TXS_HT_SKIP_CD', 'TXS_HT_SKIP_CDM' }
local function probe()
    local o = {}
    for _, l in ipairs(labels) do
        local t = GetLabelText(l)
        o[l] = { exists = DoesTextLabelExist(l) and true or false, text = t ~= 'NULL' and t or false,
                 lang = GetCurrentLanguage() }
    end
    return o
end
local out = { global = probe() }
for _, b in ipairs(BLOCKS or {}) do
    local slot = SLOT or 19
    ClearAdditionalText(slot, true)
    RequestAdditionalText(b, slot)
    local deadline = GetGameTimer() + 3000
    while not HasThisAdditionalTextLoaded(b, slot) and GetGameTimer() < deadline do Wait(0) end
    if not HasThisAdditionalTextLoaded(b, slot) then
        RequestAdditionalTextForDlc(b, slot)
        deadline = GetGameTimer() + 3000
        while not HasThisAdditionalTextLoaded(b, slot) and GetGameTimer() < deadline do Wait(0) end
    end
    out[b] = { loaded = HasThisAdditionalTextLoaded(b, slot) and true or false, labels = probe() }
    ClearAdditionalText(slot, true)
end
return out
