-- pd_property's tables. Each with a foreign key to `players` (a deleted character's rows go with it); if a
-- key can't be made (collation mismatch), the table is made without one.
--   pd_property_owned     what each character owns: their owned-property slot, the property, the custom
--                         apartment style (0 when not custom) and what was paid (trade-in gives half back).
--   pd_property_vehicles  each saved vehicle (player_vehicles.id) of a character: its display slot (their
--                         MP saved-vehicle display slot, NULL = a personal vehicle with no spot) and their
--                         saved-vehicle flags (pv.lua), what it cost when bought on a website, and the minutes
--                         played since it was impounded (impound.lua).

DB = { ready = false }

local OWNED = [[
  `citizenid` VARCHAR(50) NOT NULL,
  `slot` TINYINT UNSIGNED NOT NULL,
  `property` SMALLINT UNSIGNED NOT NULL,
  `variation` TINYINT UNSIGNED NOT NULL DEFAULT 0,
  `value` INT UNSIGNED NOT NULL DEFAULT 0,
  `bought_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`citizenid`, `slot`),
  UNIQUE KEY `pd_property_owned_once` (`citizenid`, `property`)]]

local VEHICLES = [[
  `vehicle_id` INT NOT NULL,
  `citizenid` VARCHAR(50) NOT NULL,
  `display` SMALLINT NULL,
  `flags` INT UNSIGNED NOT NULL DEFAULT 0,
  `price` INT UNSIGNED NULL,
  `impound_minutes` SMALLINT UNSIGNED NULL,
  PRIMARY KEY (`vehicle_id`),
  UNIQUE KEY `pd_property_vehicles_display` (`citizenid`, `display`)]]

local function create(name, body, keys)
    local ok = pcall(MySQL.query.await, ('CREATE TABLE IF NOT EXISTS `%s` (%s,%s) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci')
        :format(name, body, keys))
    if not ok then
        print(('^3[pd_property] could not create %s with foreign keys, creating it without^7'):format(name))
        MySQL.query.await(('CREATE TABLE IF NOT EXISTS `%s` (%s) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci')
            :format(name, body))
    end
end

CreateThread(function()
    create('pd_property_owned', OWNED, [[
  CONSTRAINT `fk_pd_property_owned_player` FOREIGN KEY (`citizenid`) REFERENCES `players` (`citizenid`)
    ON DELETE CASCADE ON UPDATE CASCADE]])
    create('pd_property_vehicles', VEHICLES, [[
  CONSTRAINT `fk_pd_property_vehicles_vehicle` FOREIGN KEY (`vehicle_id`) REFERENCES `player_vehicles` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_pd_property_vehicles_player` FOREIGN KEY (`citizenid`) REFERENCES `players` (`citizenid`)
    ON DELETE CASCADE ON UPDATE CASCADE]])
    -- Tables made before a column existed get it (price: what a car bought on a website cost, for LSC's
    -- resale value).
    pcall(MySQL.query.await, 'ALTER TABLE `pd_property_vehicles` ADD COLUMN IF NOT EXISTS `price` INT UNSIGNED NULL')
    pcall(MySQL.query.await, 'ALTER TABLE `pd_property_vehicles` ADD COLUMN IF NOT EXISTS `impound_minutes` SMALLINT UNSIGNED NULL')
    -- Their apartment mess counters (MpSavedProperty.iNumOfTimesDrank / Smoked per owned slot) and when the
    -- cleaner last came (TODLastCleaned).
    pcall(MySQL.query.await, 'ALTER TABLE `pd_property_owned` ADD COLUMN IF NOT EXISTS `drank` SMALLINT UNSIGNED NOT NULL DEFAULT 0')
    pcall(MySQL.query.await, 'ALTER TABLE `pd_property_owned` ADD COLUMN IF NOT EXISTS `smoked` SMALLINT UNSIGNED NOT NULL DEFAULT 0')
    pcall(MySQL.query.await, 'ALTER TABLE `pd_property_owned` ADD COLUMN IF NOT EXISTS `cleaned_at` INT UNSIGNED NULL')
    -- The TV as the owner left it (their MAINTAIN_TV_SAVE_GAME): JSON { on, channel, volume }.
    pcall(MySQL.query.await, 'ALTER TABLE `pd_property_owned` ADD COLUMN IF NOT EXISTS `tv_state` VARCHAR(64) NULL')
    -- The radio as the owner left it (their MAINTAIN_RADIO_SAVE_GAME): JSON { house = { on, station }, garage = ... }.
    pcall(MySQL.query.await, 'ALTER TABLE `pd_property_owned` ADD COLUMN IF NOT EXISTS `radio_state` VARCHAR(128) NULL')
    DB.ready = true
end)

function DB.wait()
    while not DB.ready do Wait(50) end
end
