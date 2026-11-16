# Tattoo parlours: build report

Data version `cd6360ed2c`. Made by `tools/tattoo/build.py` from Rockstar's tattoo shop script (run by `rockstar.py`) and the game's tattoo list (`dump.py`).

## Shops

| id | key | area | name | interior | artist | browse spot |
|---|---|---|---|---|---|---|
| 1 | `TATTOO_PARLOUR_01_HW` | Vinewood | Blazing Tattoo | v_tattoo | U_M_Y_Tattoo_01 | 323.58, 179.86, 103.59 |
| 2 | `TATTOO_PARLOUR_02_SS` | Sandy Shores | Alamo Tattoo Studio | v_tattoo2 | U_M_Y_Tattoo_01 | 1864.40, 3747.77, 33.04 |
| 3 | `TATTOO_PARLOUR_03_PB` | Paleto Bay | Paleto Tattoo Studio | v_tattoo2 | U_M_Y_Tattoo_01 | -294.04, 6199.91, 31.49 |
| 4 | `TATTOO_PARLOUR_04_VC` | Vespucci Canals | The Pit | v_tattoo | U_M_Y_Tattoo_01 | -1155.24, -1426.32, 4.96 |
| 5 | `TATTOO_PARLOUR_05_ELS` | El Burro Heights | Los Santos Tattoos | v_tattoo | U_M_Y_Tattoo_01 | 1321.56, -1652.75, 52.27 |
| 6 | `TATTOO_PARLOUR_06_GOH` | Chumash | Ink Inc Tattoos | v_tattoo | U_M_Y_Tattoo_01 | -3169.17, 1076.73, 20.84 |

## Tattoos per menu row

| row | Torso - Back | Torso - Back Full | Torso - Chest | Torso - Stomach | Head | Left Arm | Right Arm | Left Leg | Right Leg | total |
|---|---|---|---|---|---|---|---|---|---|---|
| m | 99 | 58 | 116 | 53 | 73 | 106 | 121 | 64 | 51 | 741 |
| f | 99 | 63 | 118 | 57 | 67 | 105 | 119 | 64 | 52 | 744 |

## Prices

Online price × 0.248 (the gun shop's story/Online ratio), rounded like the game's. From $25 to $18,500, middle $3,100. Putting a bought tattoo back on: $25.

Where the Online price came from (both bodies):

- Online (their tunables): 1215
- menu row median: 172
- game data's cost: 98

## Their camera and arm poses

- m: camera {'back': 219, 'front': 247, 'left': 125, 'right': 150}; arm pose {'-': 727, 'left': 8, 'right': 6}
- f: camera {'back': 223, 'front': 256, 'left': 123, 'right': 141, 'none': 1}; arm pose {'-': 729, 'left': 9, 'right': 6}

## Left out

- f `TAT_BUS_F_014` Crew Emblem: a crew emblem (no crews here)
- f `TAT_BUS_F_015` Crew Emblem: a crew emblem (no crews here)
- m `TAT_BUS_012` Crew Emblem: a crew emblem (no crews here)
- m `TAT_BUS_013` Crew Emblem: a crew emblem (no crews here)
- shop `TATTOO_PARLOUR_07_CCT`: the LS Car Meet interior isn't reachable

## Against illenium-appearance's old list

1420 of illenium's 1427 tattoo/body pairs are sold here. The others are not in the game's shop list for that body, or their menu doesn't list them.
- missing: m TAT_H3_042 (Hearts)
- missing: f TAT_H3_042 (Hearts)
- missing: m TAT_H3_043 (Diamonds)
- missing: f TAT_H3_043 (Diamonds)
- missing: m TAT_H3_044 (Clubs)
- missing: f TAT_H3_044 (Clubs)
- missing: f TAT_FM_204 (Brotherhood)

- `TATTOO_PARLOUR_02_SS`: their artist spot is at standing height; put on the floor.
- `TATTOO_PARLOUR_03_PB`: their artist spot is at standing height; put on the floor.
