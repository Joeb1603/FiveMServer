# Barber shops: build report

Data version `8938090574`, made by `tools/barber/build.py` from `rs_barber.json` (Rockstar's barber script, run by `rockstar.py`) and the game dumps.

## Shops

| Id | Shop | Name | Area | Interior | Banner |
|---|---|---|---|---|---|
| 1 | `HAIRDO_SHOP_01_BH` | Bob Mulét Hair & Beauty | Rockford Hills | v_hairdresser | ShopUI_Title_HighEndSalon |
| 2 | `HAIRDO_SHOP_02_SC` | Herr Kutz Barber | Davis | v_barbers | ShopUI_Title_Barber |
| 3 | `HAIRDO_SHOP_03_V` | Beachcombover Barbers | Vespucci | v_barbers | ShopUI_Title_Barber2 |
| 4 | `HAIRDO_SHOP_04_SS` | O'Sheas Barbers | Sandy Shores | v_barbers | ShopUI_Title_Barber3 |
| 5 | `HAIRDO_SHOP_05_MP` | Herr Kutz Barber | Mirror Park | v_barbers | ShopUI_Title_Barber |
| 6 | `HAIRDO_SHOP_06_HW` | Hair On Hawick Barbers | Hawick | v_barbers | ShopUI_Title_Barber4 |
| 7 | `HAIRDO_SHOP_07_PB` | Herr Kutz Barber | Paleto Bay | v_barbers | ShopUI_Title_Barber |

Left out: `HAIRDO_SHOP_CASINO_APT` (no casino penthouse).

illenium-appearance's barber stores against ours (nearest shop):

- (-814.2, -183.7, 37.6): `HAIRDO_SHOP_01_BH`, 8.6 m
- (136.8, -1708.4, 29.3): `HAIRDO_SHOP_02_SC`, 4.2 m
- (-1282.6, -1116.8, 7.0): `HAIRDO_SHOP_03_V`, 4.6 m
- (1931.4, 3729.7, 32.8): `HAIRDO_SHOP_04_SS`, 4.2 m
- (1212.8, -472.9, 65.2): `HAIRDO_SHOP_05_MP`, 4.9 m
- (-32.9, -152.3, 56.1): `HAIRDO_SHOP_06_HW`, 4.4 m
- (-278.1, 6228.5, 30.7): `HAIRDO_SHOP_07_PB`, 4.3 m

## Menus

| Menu | Men | Women | Price range |
|---|---|---|---|
| Hairstyles | 47 | 49 | $0 - $1,500 |
| Beards | 30 | 0 | $35 - $1,250 |
| Eyebrows | 35 | 35 | $125 - $260 |
| Chest | 18 | 0 | $275 - $655 |
| Contacts | 32 | 32 | $1,100 - $4,950 |
| Face Paints | 93 | 93 | $25 - $10,500 |
| Blusher | 0 | 8 | $0 - $250 |
| Eye | 26 | 26 | $25 - $495 |
| Lipstick | 11 | 11 | $0 - $260 |

Prices: Online price x 0.248, rounded (5 below $1,000, 50 below $10,000, else 250); free rows stay free.

## Hairstyles newer than their source

- m: Short Curls Fade (`CLO_SCM_H_0_0`, drawable 79)
- m: Curtains (`CLO_SCM_H_1_0`, drawable 80)
- m: Knotless Braids (`CLO_X7M_H_0_0`, drawable 81)
- m: Shoulder Length Tousled (`CLO_X8M_H_0_0`, drawable 82)
- f: Buzzcut (`CLO_X6F_H_0_0`, drawable 83)
- f: Baby Braids (`CLO_SCF_H_0_0`, drawable 84)
- f: Knotless Braids (`CLO_X7F_H_0_0`, drawable 85)
- f: Shaggy Octopus (`CLO_X8F_H_0_0`, drawable 86)

Priced at the median of their hair rows.

## Hair overlays

- m: 178 hair items with an overlay; none by their code: 22:0, 22:1, 22:2, 22:3, 22:4, 23:0, 58:0, 82:0
- f: 174 hair items with an overlay; none by their code: 14:0, 14:1, 14:2, 14:3, 14:4, 14:5, 18:0, 18:1, 18:2, 18:3, 18:4, 18:5, 23:0, 23:1, 23:2, 23:3, 23:4, 24:0, 58:0, 61:0, 80:0, 86:0

Creator hairstyles (drawables 0 to n-1) without an overlay:
- m: 24 hairstyles, without: [22, 23]
- f: 25 hairstyles, without: [14, 18, 23, 24]
