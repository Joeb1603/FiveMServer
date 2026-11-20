-- Which of these native names exist in this runtime, and what a few text labels say. Prefix: NAMES={'A','B'} LABELS={'X'}
local out = { natives = {}, labels = {} }
for _, n in ipairs(NAMES or {}) do out.natives[n] = type(_G[n]) == 'function' end
for _, l in ipairs(LABELS or {}) do out.labels[l] = GetLabelText(l) end
return out
