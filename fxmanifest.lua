fx_version 'cerulean'
game 'gta5'
lua54 'yes'
name 'vanta-drugs'
author 'Vanta Core (based on qb-drugs by Kakarot)'
description 'Corner selling to NPCs, dealers and drug deliveries for Vanta Core, all decided by the server'
version '2.0.0'
repository 'https://github.com/Vanta-Core-FiveM/vanta-drugs'

-- Resources that use qb-drugs's names keep working.
provide 'qb-drugs'

shared_scripts {
    '@vanta-core/shared/locale.lua',
    'locales/en.lua',
    'locales/*.lua',
    'config.lua',
}

-- No PolyZone or progressbar needed: lib/zones.lua does the box checks and lib/client.lua the progress bar.
client_scripts {
    'lib/client.lua',
    'lib/zones.lua',
    'client/deliveries.lua',
    'client/cornerselling.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
    'server/cornerselling.lua',
}

dependencies {
    'vanta-core',
    'oxmysql',
}
