"""Our own rules for the phone and the browser (everything else comes from Rockstar's scripts)."""

# Their app script -> the app key pd_phone uses.
APP_KEYS = {
    "appMPEmail": "email", "appTextMessage": "texts", "appContacts": "contacts", "AppJIPMP": "quickjob",
    "appMPJobListNEW": "joblist", "appSettings": "settings", "appCamera": "camera", "appInternet": "internet",
    "appMPBossAgency": "boss", "appTrackify": "trackify",
}

# Apps taken off Online's home screen (Joe, 2026-11-28: "get rid of quick join and job list and securo serve from
# phone"). The ones left keep their order and move up into the freed slots, as their sheet fills slots in order.
REMOVED_APPS = {"quickjob", "joblist", "boss"}

# Apps of ours put on the home screen after theirs, in the next free slots, as their sheet fills it
# (SET_DATA_SLOT 1: slot, icon, 0, label, alpha 255). The GPS (Joe, 2026-11-28: "add a gps app. minimap only shows
# up on foot if that app is currently open"; 2026-12-09 he picked story mode's Trackify icon, 42, and the name GPS):
# its label is ours (PD_GPS, AddTextEntry in pd_phone's client/gps.lua).
EXTRA_APPS = [{"app": "gps", "icon": 42, "label": "PD_GPS"}]

# Settings row (their SETTING_ index) -> the field kept per character in qbx metadata `pd_phone`. In
# Online these are the MP_STAT_FM_CELLPHONE_* stats; Profile is the Snapmatic quick-launch row there.
SETTING_KEYS = {"0": "quicklaunch", "1": "ringtone", "2": "theme", "3": "vibrate", "4": "wallpaper", "5": "invite"}

# A fresh Online character's choices: what their settings table has selected (Fill_All_Phone_Settings and
# the Settings app's Online block), which is also what their stats give before anything is changed.
SETTING_DEFAULTS = {"quicklaunch": 0, "ringtone": 0, "theme": 1, "vibrate": 1, "wallpaper": 0, "invite": 1}

# Purchases whose recorded failure isn't the live one, and the kind whose failure stands in for it.
BUY_SAME_AS = {"officegarage": "office"}
BUY_SAME_AS_WHY = {"officegarage": "the run has no garage picked, so their code went to its 'nothing changed' "
                                    "branch; live, the choice is made on the office's own pages"}

# Sites their browser turns away in Online (SF_BAWSAQ in website_private.sch sends the stock market
# sites to their own error page in multiplayer): site id -> the page it goes to.
BLOCKED_SITES = {"4": "WWW_BAWSAQ_COM_S_ERROR", "7": "WWW_LCN_D_EXCHANGE_COM_S_ERROR"}

# Cars newer than their 2022 script have pages in the site movies but no price in their code, so the movie
# hides them. For now (Joe: "just make it up") every page past the end of their table gets a made-up price:
# from the upper part of that site's real prices (`from` = the quantile it starts at), picked by page number,
# rounded to `round`; `pages` = how many pages past the end are given one.
MADE_UP = {"pages": 60, "from": 0.5, "round": 5000}
