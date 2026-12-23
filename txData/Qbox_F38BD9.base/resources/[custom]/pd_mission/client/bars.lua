-- GTA Online's bottom-right bars (a black strip with a label and a value), drawn every frame by the HUD loop:
-- the lives left now, timers later. Their strip is the game's own texture (timerbars / all_black_bg).

Bars = {}

local X, WIDTH, HEIGHT = 0.918, 0.165, 0.035          -- the strip's centre, as wide and high as Online's
local FIRST_Y, STEP = 0.955, 0.038                    -- the lowest strip's centre (0.984 hung off the bottom edge); each next one this much higher
local RIGHT = X + WIDTH / 2

local function text(str, scale, wrapEnd, x, y, red)
    SetTextFont(0)
    SetTextScale(0.0, scale)
    if red then SetTextColour(224, 50, 50, 255) else SetTextColour(240, 240, 240, 255) end
    SetTextRightJustify(true)
    SetTextWrap(0.0, wrapEnd)
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(str)
    EndTextCommandDisplayText(x, y)
end

local function widthOf(str, scale)
    BeginTextCommandGetWidth('STRING')
    AddTextComponentSubstringPlayerName(str)
    SetTextFont(0)
    SetTextScale(0.0, scale)
    return EndTextCommandGetWidth(true)
end

local METER_W, METER_H = 0.069, 0.011           -- Online's meter, at the strip's right end
local METER_X = RIGHT - 0.008 - METER_W / 2

--- Draw the bars for this frame, the first of the list lowest: { { label = , value = , red = }, ... }, or with a
--- meter (0 to 1; `colour` other than white, `off` while it flashes) or `dots` ({ done, of }) in place of the value.
function Bars.draw(list)
    if #list == 0 then return end
    if not HasStreamedTextureDictLoaded('timerbars') then
        RequestStreamedTextureDict('timerbars', true)
        return
    end
    for n, bar in ipairs(list) do
        local y = FIRST_Y - (n - 1) * STEP
        DrawSprite('timerbars', 'all_black_bg', X, y, WIDTH, HEIGHT, 0.0, 255, 255, 255, 140)
        -- (a label ends where the meter or a wide value begins: INTIMIDATION and TAKE ran into theirs)
        local stop = RIGHT - 0.062
        if bar.meter then stop = METER_X - METER_W / 2 - 0.004
        elseif bar.value then stop = math.min(stop, RIGHT - 0.012 - widthOf(bar.value, 0.425)) end
        text(bar.label, 0.288, stop, X, y - 0.011, bar.red)
        if bar.meter then
            DrawRect(METER_X, y, METER_W, METER_H, 100, 100, 100, 255)
            local c = bar.colour or { 240, 240, 240 }
            if not bar.off then DrawRect(METER_X - METER_W * (1.0 - bar.meter) / 2, y, METER_W * bar.meter, METER_H, c[1], c[2], c[3], 255) end
        elseif bar.dots then                        -- (a disc for each to do, filled once it is done)
            for k = 1, bar.dots[2] do
                local on = k <= bar.dots[1]
                DrawSprite('timerbars', 'circle_checkpoints', RIGHT - 0.013 - (bar.dots[2] - k) * 0.0094, y, 0.012, 0.021, 0.0,
                           on and 93 or 0, on and 182 or 0, on and 229 or 0, 255)
            end
        else
            text(bar.value, 0.425, RIGHT - 0.008, X, y - 0.0165, bar.red)
        end
    end
end
