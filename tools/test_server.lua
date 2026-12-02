-- Tests for vanta-drugs's server, run with stock Lua 5.4 against fake natives and a fake Vanta Core.
-- Usage (from the repo root): lua tools/test_server.lua
local failures, passes = 0, 0
local realPrint = print
local function check(name, cond, detail)
    if cond then passes = passes + 1 else
        failures = failures + 1
        realPrint('FAIL ' .. name .. (detail ~= nil and (': ' .. tostring(detail)) or ''))
    end
end
print = function() end

local function read(path)
    local f = assert(io.open(path, 'rb'))
    local s = f:read('a')
    f:close()
    return s
end
local function loadFile(path)
    local src = read(path):gsub('`([^`\n]*)`', "joaat('%1')"):gsub('([%w_%.%[%]\'"]+)%s*([%+%-%*/])=%s*', '%1 = %1 %2 ')
    assert(load(src, '@' .. path, 't', _G))()
end

-- ── natives ──
local V = {}
V.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, V) end
V.__len = function(v) return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) end
function vector3(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end
function joaat(s) local h = 0 for i = 1, #s do h = (h * 31 + s:lower():byte(i)) % 4294967296 end return h end
json = { encode = function(t) return string.format('{"x":%s,"y":%s,"z":%s,"min":%s,"max":%s}', t.x, t.y, t.z, t.min, t.max) end,
    decode = function(s) local t = {} for k, v in s:gmatch('"(%w+)":([%-%d%.]+)') do t[k] = tonumber(v) end return t end }
local now, clock = 0, 1000
function GetGameTimer() return now end
os.time = function() return clock end
function CreateThread(fn) coroutine.resume(coroutine.create(fn)) end
function Wait() coroutine.yield() end
function SetTimeout(_, fn) fn() end
function GetConvar(_, d) return d end
local rolls = {}
math.random = function(a, b)
    local r = table.remove(rolls, 1)
    if r then return r end
    if a and b then return b end -- default: the top of every range (interested, no robbery, no scam, no alert)
    return a or 0.5
end

local ents = {}
function NetworkGetEntityFromNetworkId(net) return ents[net] and net or 0 end
function DoesEntityExist(e) return ents[e] ~= nil end
function GetEntityType(e) return ents[e] and ents[e].type or 0 end
function GetEntityCoords(e) return ents[e].coords end
function GetEntityHealth(e) return ents[e].health or 200 end
function GetVehiclePedIsIn(ped) return ents[ped] and ents[ped].veh or 0 end
function SetEntityCoords(e, x, y, z) ents[e].coords = vector3(x, y, z) end

local online = {}
function GetPlayers() local l = {} for id in pairs(online) do l[#l + 1] = tostring(id) end return l end
function GetPlayerPed(id) id = tonumber(id) return online[id] and (1000 + id) or 0 end

local sent, alerts = {}, {}
function TriggerClientEvent(name, target, ...) sent[#sent + 1] = { name = name, target = target, args = { ... } } end
function TriggerEvent(name, ...) if name == 'vanta-policejob:server:Alert' then alerts[#alerts + 1] = { ... } end end
local net, handlers = {}, {}
function RegisterNetEvent(name, fn) net[name] = fn end
function AddEventHandler(name, fn) handlers[name] = handlers[name] or {} table.insert(handlers[name], fn) end
local hourNow = 12
local states = { ['vanta-inventory'] = 'started', ['vanta-weathersync'] = 'started', ['vanta-phone'] = 'started' }
function GetResourceState(name) return states[name] or 'missing' end
function GetCurrentResourceName() return 'vanta-drugs' end

-- ── fake database ──
local dealerRows = { { name = 'Saved Sam', coords = '{"x":500,"y":0,"z":0}', time = '{"min":0,"max":23}', createdby = 'X' } }
local queries = {}
MySQL = {
    query = { await = function(q, p)
        queries[#queries + 1] = { q = q, p = p }
        if q:find('^SELECT') then return dealerRows end
        if q:find('^DELETE') then for i, r in ipairs(dealerRows) do if r.name == p[1] then table.remove(dealerRows, i) end end end
        return {}
    end },
    insert = { await = function(q, p)
        queries[#queries + 1] = { q = q, p = p }
        dealerRows[#dealerRows + 1] = { name = p[1], coords = p[2], time = p[3], createdby = p[4] }
        return #dealerRows
    end },
}

-- ── fake core, inventory, phone ──
local players, callbacks, commands, notes = {}, {}, {}, {}
local items, shops, opened, texts = {}, {}, {}, {}
local cops = 0
local hook, listener
local inventory = {
    GetItemCount = function(_, src, name) return (items[src] or {})[name] or 0 end,
    GetItemsByName = function(_, src, name) local n = (items[src] or {})[name] or 0 return n > 0 and { { slot = 1, amount = n } } or {} end,
    RemoveItem = function(_, src, name, n)
        if ((items[src] or {})[name] or 0) < n then return false end
        items[src][name] = items[src][name] - n
        return true
    end,
    AddItem = function(_, src, name, n) items[src][name] = (items[src][name] or 0) + n return true end,
    CreateShop = function(_, s) shops[s.name] = s end,
    OpenShop = function(_, src, name) opened[#opened + 1] = { src = src, name = name } end,
    AddHook = function(_, _, fn) hook = fn return 1 end,
    AddListener = function(_, _, fn) listener = fn return 1 end,
}
local Core = { Functions = {}, Commands = {}, Shared = { Items = setmetatable({}, { __index = function(_, k) return { name = k, label = k:upper() } end }) } }
function Core.Functions.GetPlayer(id) return players[id] end
function Core.Functions.Notify(id, text, kind) notes[#notes + 1] = { id = id, text = text, kind = kind } end
function Core.Functions.CreateCallback(name, fn) callbacks[name] = fn end
function Core.Functions.GetDutyCount() return cops end
function Core.Commands.Add(name, _, _, _, fn, perm) commands[name] = { fn = fn, perm = perm } end
exports = setmetatable({}, {
    __call = function(_, name, fn) _G['export_' .. name] = fn end,
    __index = function(_, name)
        if name == 'vanta-core' then return { GetCoreObject = function() return Core end, ExecuteSqlFile = function() return true end } end
        if name == 'vanta-inventory' then return inventory end
        if name == 'vanta-weathersync' then return { getTime = function() return hourNow, 0 end } end
        if name == 'vanta-phone' then return { SendText = function(_, from, to, text) texts[#texts + 1] = { from = from, to = to, text = text } return true end } end
    end,
})

local function join(id, pos)
    online[id] = true
    local p = { PlayerData = { source = id, citizenid = 'C' .. id, money = { cash = 0 }, metadata = { rep = {} }, charinfo = { phone = '555' .. id, firstname = 'A' } }, Functions = {} }
    function p.Functions.AddMoney(kind, n) p.PlayerData.money[kind] = p.PlayerData.money[kind] + n return true end
    function p.Functions.GetRep(k) return p.PlayerData.metadata.rep[k] or 0 end
    function p.Functions.AddRep(k, n) p.PlayerData.metadata.rep[k] = (p.PlayerData.metadata.rep[k] or 0) + n end
    function p.Functions.RemoveRep(k, n) p.PlayerData.metadata.rep[k] = math.max(0, (p.PlayerData.metadata.rep[k] or 0) - n) end
    players[id] = p
    ents[1000 + id] = { type = 1, coords = pos }
    items[id] = {}
    return p
end
local function npc(id, pos, health) ents[id] = { type = 1, coords = pos, health = health or 200 } return id end
local function walk(id, pos) ents[1000 + id].coords = pos end

local function from(src, name, ...) _G.source = src net[name](...) _G.source = nil end
local function cb(src, name, ...)
    local r
    callbacks[name](src, function(v) r = v end, ...)
    return r
end
local function lastNote(id) for i = #notes, 1, -1 do if notes[i].id == id then return notes[i] end end end

Config = nil
loadFile('../vanta-core/shared/locale.lua')
loadFile('locales/en.lua')
loadFile('config.lua')
Config.Dealers = { fred = { name = 'Fred', coords = vector3(100, 0, 0), time = { min = 8, max = 20 } } }
loadFile('server/main.lua')
loadFile('server/cornerselling.lua')
local D = Drugs

local A = join(1, vector3(0, 0, 0))
local B = join(2, vector3(1, 0, 0))

-- ── the old holes are gone ──
for _, name in ipairs({ 'qb-drugs:server:sellCornerDrugs', 'qb-drugs:server:robCornerDrugs', 'qb-drugs:server:giveStealItems',
    'qb-drugs:server:successDelivery', 'qb-drugs:server:giveDeliveryItems', 'qb-drugs:server:updateDealerItems',
    'vanta-drugs:server:sellCornerDrugs', 'vanta-drugs:server:successDelivery', 'vanta-drugs:server:giveDeliveryItems' }) do
    check(name .. ' (client-trusted in qb) no longer exists', net[name] == nil)
end

-- ── corner selling ──
check('selling with no drugs is refused', cb(1, 'vanta-drugs:server:StartSelling') == nil and lastNote(1).text == Lang:t('error.has_no_drugs'))
items[1].weed_skunk = 20
Config.MinimumDrugSalePolice = 1
check('needs police on duty (checked on the server, not the client\'s cop count)', cb(1, 'vanta-drugs:server:StartSelling') == nil)
Config.MinimumDrugSalePolice = 0
ents[1001].veh = 77
check('not from a vehicle', cb(1, 'vanta-drugs:server:StartSelling') == nil)
ents[1001].veh = nil
check('asking an NPC before starting does nothing', cb(1, 'vanta-drugs:server:Approach', npc(500, vector3(3, 0, 0))) == nil)
local drugs = cb(1, 'vanta-drugs:server:StartSelling')
check('start selling lists the drugs the server sees', drugs and drugs[1].item == 'weed_skunk' and drugs[1].amount == 20)

check('a player can\'t be sold to as an NPC', cb(1, 'vanta-drugs:server:Approach', 1002) == nil)
now = now + 5000
npc(501, vector3(40, 0, 0))
check('an NPC across the street is too far', cb(1, 'vanta-drugs:server:Approach', 501) == nil)
now = now + 5000
npc(502, vector3(3, 0, 0), 0)
check('a dead NPC doesn\'t buy', cb(1, 'vanta-drugs:server:Approach', 502) == nil)
now = now + 5000
check('a made-up network id is refused', cb(1, 'vanta-drugs:server:Approach', 99999) == nil)
now = now + 5000
rolls = { 1 }
check('the server rolls "not interested"', cb(1, 'vanta-drugs:server:Approach', 500) == nil)
now = now + 5000
check('and the same NPC can\'t be asked again', cb(1, 'vanta-drugs:server:Approach', 500) == nil)
npc(503, vector3(2, 0, 0))
check('asking again straight away is rate limited', cb(1, 'vanta-drugs:server:Approach', 503) == nil)
now = now + 5000
npc(504, vector3(2, 0, 0))
local offer = cb(1, 'vanta-drugs:server:Approach', 504)
local per = Config.DrugsPrice.weed_skunk
check('an offer from the server', offer and offer.amount == 15 and offer.price == per.max * 15, offer and offer.price)
check('the price comes from config (qb took the price the client sent)', offer and offer.price <= per.max * offer.amount and offer.price >= per.min * offer.amount)

-- finishing without accepting, or too early
from(1, 'vanta-drugs:server:FinishSale')
check('finishing a sale that wasn\'t started pays nothing', A.PlayerData.money.cash == 0)
offer = cb(1, 'vanta-drugs:server:Approach', 504)
check('one open offer at a time', offer == nil)
ents[504].coords = vector3(1, 0, 0)
local dur = cb(1, 'vanta-drugs:server:Accept')
check('accepting starts the hand-off', dur == Config.SaleTime)
from(1, 'vanta-drugs:server:FinishSale')
check('a hand-off finished too soon pays nothing', A.PlayerData.money.cash == 0 and items[1].weed_skunk == 20)

now = now + 5000
npc(505, vector3(1, 0, 0))
offer = cb(1, 'vanta-drugs:server:Approach', 505)
cb(1, 'vanta-drugs:server:Accept')
now = now + Config.SaleTime
ents[505].coords = vector3(30, 0, 0)
from(1, 'vanta-drugs:server:FinishSale')
check('the buyer must still be there', A.PlayerData.money.cash == 0)

now = now + 5000
npc(506, vector3(1, 0, 0))
offer = cb(1, 'vanta-drugs:server:Approach', 506)
cb(1, 'vanta-drugs:server:Accept')
now = now + Config.SaleTime
items[1].weed_skunk = 3
from(1, 'vanta-drugs:server:FinishSale')
check('bags dropped before the hand-off: no sale', A.PlayerData.money.cash == 0 and items[1].weed_skunk == 3)
items[1].weed_skunk = 20

now = now + 5000
npc(507, vector3(1, 0, 0))
offer = cb(1, 'vanta-drugs:server:Approach', 507)
cb(1, 'vanta-drugs:server:Accept')
now = now + Config.SaleTime
local before = #alerts
rolls = { 1 } -- the police roll
from(1, 'vanta-drugs:server:FinishSale')
check('a sale pays the server\'s price', A.PlayerData.money.cash == offer.price, A.PlayerData.money.cash)
check('and takes the bags', items[1].weed_skunk == 20 - offer.amount)
check('the server rolls the police alert (qb did it on the client)', #alerts == before + 1 and alerts[#alerts][1] == 1)

-- lowball
now = now + 5000
npc(508, vector3(1, 0, 0))
rolls = { 100, 1, 2, 100, 30, 1, 4 } -- interested, drug 1, 2 bags, no robbery, price roll, scam, scam price
offer = cb(1, 'vanta-drugs:server:Approach', 508)
check('a lowball price is also the server\'s', offer and offer.price == 8 and offer.amount == 2)
from(1, 'vanta-drugs:server:Decline')

-- robbery
now = now + 5000
npc(509, vector3(2, 0, 0))
rolls = { 100, 1, 4, 1 } -- interested, drug 1, 4 bags, robbed
local stock = items[1].weed_skunk
local r = cb(1, 'vanta-drugs:server:Approach', 509)
check('a robbery is decided by the server', r and r.robbed and items[1].weed_skunk == stock - 4)
from(2, 'vanta-drugs:server:Recover', 509)
check('the robber must be down to take the bags back', (items[2].weed_skunk or 0) == 0)
ents[509].health = 0
from(2, 'vanta-drugs:server:Recover', 509)
check('then they can be taken back (once)', items[2].weed_skunk == 4)
from(2, 'vanta-drugs:server:Recover', 509)
check('only once (qb gave them to anyone who named the item and amount)', items[2].weed_skunk == 4)
from(1, 'vanta-drugs:server:Recover', 504)
check('nothing to take off someone who didn\'t rob you', (items[1].weed_skunk or 0) == stock - 4)

-- wandering off
walk(1, vector3(50, 0, 0))
now = now + 5000
npc(510, vector3(51, 0, 0))
check('walking off your corner stops the selling', cb(1, 'vanta-drugs:server:Approach', 510) == nil and D.Corner[1] == nil)
walk(1, vector3(0, 0, 0))

-- ── dealers ──
check('dealers from the database are loaded', D.Dealers['Saved Sam'] ~= nil)
local pub = cb(1, 'vanta-drugs:server:RequestConfig')
check('clients get names and positions only', pub.fred and pub.fred.name == 'Fred' and pub.fred.createdby == nil)
check('knocking from away from the door', cb(1, 'vanta-drugs:server:Knock', 'fred') == false)
walk(1, vector3(100, 1, 0))
check('knocking at the door when the dealer is home', cb(1, 'vanta-drugs:server:Knock', 'fred') == true)
hourNow = 23
check('he isn\'t home at 23:00 (the server\'s clock)', cb(1, 'vanta-drugs:server:Knock', 'fred') == false)
from(1, 'vanta-drugs:server:dealerShop', 'fred')
check('no shop when he isn\'t home', #opened == 0)
hourNow = 12

-- shop
walk(1, vector3(0, 0, 0))
from(1, 'vanta-drugs:server:dealerShop', 'fred')
check('the shop only opens at the door (qb trusted the dealer the client named)', #opened == 0)
walk(1, vector3(100, 1, 0))
from(1, 'vanta-drugs:server:dealerShop', 'fred')
local shop = shops.vantadrugs_1
check('the shop opens at the door', #opened == 1 and shop ~= nil)
check('only products your rep allows', shop and #shop.items == 1 and shop.items[1].name == 'weed_whitewidow')
A.PlayerData.metadata.rep.dealer = 40
from(1, 'vanta-drugs:server:dealerShop', 'fred')
check('more rep, more products', #shops.vantadrugs_1.items == 3)
local data = { shop = { name = 'vantadrugs_1' }, item = { name = 'weed_whitewidow' }, amount = 10 }
check('buying within the stock is allowed', hook('vantadrugs_1', data) ~= false)
listener('vantadrugs_1', data)
check('and comes off the shared stock', D.Stock.fred[1] == 140)
check('more than the stock is refused', hook('vantadrugs_1', { shop = { name = 'vantadrugs_1' }, item = { name = 'weed_whitewidow' }, amount = 141 }) == false)
check('other shops are left alone', hook('247supermarket', { shop = { name = '247supermarket' }, item = { name = 'water' }, amount = 999 }) == nil)

-- ── deliveries ──
walk(1, vector3(0, 0, 0))
check('no delivery job away from the dealer', cb(1, 'vanta-drugs:server:RequestDelivery', 'fred') == nil)
walk(1, vector3(100, 1, 0))
rolls = { 1, 1, 2 } -- item 1, location 1, 2 bricks
local job = cb(1, 'vanta-drugs:server:RequestDelivery', 'fred')
check('a delivery job from the server', job and job.item == 'weed_brick' and job.amount == 2 and job.label == 'Stripclub')
check('the goods are handed over', items[1].weed_brick == 2)
check('the client isn\'t told the payout', job and job.payout == nil)
check('a phone text with the drop-off', #texts == 1 and texts[1].to == '5551' and texts[1].text:find('Stripclub'))
check('one job at a time', cb(1, 'vanta-drugs:server:RequestDelivery', 'fred') == nil)

check('the drop-off can\'t start away from the server\'s destination', cb(1, 'vanta-drugs:server:StartDrop') == nil)
walk(1, Config.DeliveryLocations[1].coords)
before = #alerts
rolls = { 1 }
check('it starts at the destination', cb(1, 'vanta-drugs:server:StartDrop') == Config.DeliveryDropTime)
check('and may alert the police (server roll)', #alerts == before + 1)
local cash0 = A.PlayerData.money.cash
from(1, 'vanta-drugs:server:FinishDrop')
check('finishing too soon pays nothing', A.PlayerData.money.cash == cash0 and items[1].weed_brick == 2)
local cash = A.PlayerData.money.cash
cb(1, 'vanta-drugs:server:StartDrop')
now = now + Config.DeliveryDropTime
from(1, 'vanta-drugs:server:FinishDrop')
check('on time with the right amount: full payout', A.PlayerData.money.cash == cash + 2000, A.PlayerData.money.cash - cash)
check('the bricks are taken', items[1].weed_brick == 0)
check('rep goes up', A.PlayerData.metadata.rep.dealer == 41)
from(1, 'vanta-drugs:server:FinishDrop')
check('can\'t be paid twice', A.PlayerData.money.cash == cash + 2000)

-- late and short
walk(1, vector3(100, 1, 0))
clock = clock + 100
rolls = { 1, 1, 3 }
cb(1, 'vanta-drugs:server:RequestDelivery', 'fred')
items[1].weed_brick = 1 -- sold two elsewhere
clock = clock + Config.DeliveryTime + 1
walk(1, Config.DeliveryLocations[1].coords)
cash = A.PlayerData.money.cash
cb(1, 'vanta-drugs:server:StartDrop')
now = now + Config.DeliveryDropTime
from(1, 'vanta-drugs:server:FinishDrop')
check('late and short pays only for what is handed over (qb paid for bricks it never took)', A.PlayerData.money.cash == cash + 250, A.PlayerData.money.cash - cash)
check('rep goes down', A.PlayerData.metadata.rep.dealer == 40)

-- police on duty multiply the payout
walk(1, vector3(100, 1, 0))
clock = clock + 100
rolls = { 1, 1, 1 }
cb(1, 'vanta-drugs:server:RequestDelivery', 'fred')
walk(1, Config.DeliveryLocations[1].coords)
cops = 2
cash = A.PlayerData.money.cash
cb(1, 'vanta-drugs:server:StartDrop')
now = now + Config.DeliveryDropTime
from(1, 'vanta-drugs:server:FinishDrop')
check('police on duty raise the payout', A.PlayerData.money.cash == cash + 1000 * 2 * Config.PoliceDeliveryModifier)
cops = 0

-- ── commands ──
check('dealer commands are admin only', commands.newdealer.perm == 'admin' and commands.deletedealer.perm == 'admin' and commands.dealers.perm == 'admin' and commands.dealergoto.perm == 'admin')
commands.newdealer.fn(1, { "x'); DROP TABLE dealers; --", '5', '22' })
local q = queries[#queries]
check('/newdealer uses parameters', q.q:find('VALUES %(%?, %?, %?, %?%)') and q.p[1]:find('DROP'))
commands.newdealer.fn(1, { 'Bad', '5', '99' })
check('/newdealer checks the hours', D.Dealers.Bad == nil)
commands.deletedealer.fn(1, { 'fred' })
check('/deletedealer only removes placed dealers (config ones stay)', D.Dealers.fred ~= nil)
commands.deletedealer.fn(1, { 'Saved Sam' })
check('/deletedealer', D.Dealers['Saved Sam'] == nil and queries[#queries].p[1] == 'Saved Sam')
check('GetDealers export', type(_G.export_GetDealers) == 'function' and _G.export_GetDealers().fred ~= nil)

-- ── client files compile, and every text key exists ──
for _, file in ipairs({ 'client/cornerselling.lua', 'client/deliveries.lua', 'lib/client.lua', 'lib/zones.lua' }) do
    local ok, err = load(read(file), '@' .. file)
    check(file .. ' compiles', ok ~= nil, err)
end
for _, file in ipairs({ 'server/main.lua', 'server/cornerselling.lua', 'client/cornerselling.lua', 'client/deliveries.lua', 'lib/client.lua' }) do
    local src = read(file)
    for key in src:gmatch("Lang:t%('([%w_%.]+)'") do if key:sub(-1) ~= '.' then check('English has ' .. key, Lang:t(key) ~= key) end end
    for key in src:gmatch("notify%('([%w_]+%.[%w_]+)'") do check('English has ' .. key, Lang:t(key) ~= key) end
    for key in src:gmatch("Notify%(%w+, '([%w_]+%.[%w_]+)'") do check('English has ' .. key, Lang:t(key) ~= key) end
    for key in src:gmatch("'(error%.[%w_]+)'") do check('English has ' .. key, Lang:t(key) ~= key) end
end

realPrint(('%d passed, %d failed'):format(passes, failures))
os.exit(failures == 0 and 0 or 1)
