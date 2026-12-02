-- vanta-drugs server: shared helpers, dealers (shop, deliveries) and the admin commands.
-- Clients only ask. The server picks every price, item, amount and destination, checks distances and items,
-- times the drop-off and pays from config.

Core = exports['vanta-core']:GetCoreObject()

Drugs = {} -- shared with server/cornerselling.lua, and the tests

local Dealers = {}        -- [key] = { key, name, coords = vector3, time = { min, max }, createdby, db = bool }
local Stock = {}          -- [dealerKey] = { [product index] = amount left }
local ShopDealer = {}     -- [shop name] = dealer key (shops are made per player)
local Deliveries = {}     -- [citizenid] = { dealer, item, amount, payout, location, coords, label, deadline }
local pending = {}        -- [src] = { kind, startedAt, duration }
local lastRequest = {}    -- [src] = os.time() of the last delivery request
local hooks = {}

function Drugs.Now() return GetGameTimer() end

function Drugs.Inv()
    return exports['vanta-inventory']
end

function Drugs.Notify(src, key, kind, subs)
    Core.Functions.Notify(src, Lang:t(key, subs), kind or 'primary')
end

function Drugs.Coords(src)
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 then return nil end
    return GetEntityCoords(ped)
end

function Drugs.Near(src, coords, distance)
    local here = Drugs.Coords(src)
    return here ~= nil and coords ~= nil and #(here - vector3(coords.x, coords.y, coords.z)) <= distance
end

function Drugs.InVehicle(src)
    local ped = GetPlayerPed(src)
    return ped ~= 0 and GetVehiclePedIsIn(ped, false) ~= 0
end

function Drugs.Count(src, item)
    local ok, n = pcall(function() return Drugs.Inv():GetItemCount(src, item) end)
    return ok and tonumber(n) or 0
end

function Drugs.Label(item)
    local data = Core.Shared.Items[item]
    return data and data.label or item
end

--- Removes `amount` of an item, slot by slot (an item can be split over several slots).
function Drugs.Take(src, item, amount, reason)
    if amount <= 0 or Drugs.Count(src, item) < amount then return false end
    local left = amount
    local ok, stacks = pcall(function() return Drugs.Inv():GetItemsByName(src, item) end)
    for _, stack in ipairs(ok and stacks or {}) do
        local n = math.min(left, stack.amount or 0)
        if n > 0 and Drugs.Inv():RemoveItem(src, item, n, stack.slot, reason) then left = left - n end
        if left <= 0 then break end
    end
    if left < amount then TriggerClientEvent('vanta-inventory:client:ItemBox', src, Core.Shared.Items[item], 'remove') end
    return left <= 0
end

function Drugs.Give(src, item, amount, info, reason)
    local ok, done = pcall(function() return Drugs.Inv():AddItem(src, item, amount, false, info or false, reason) end)
    if ok and done then TriggerClientEvent('vanta-inventory:client:ItemBox', src, Core.Shared.Items[item], 'add') end
    return ok and done
end

--- A server-side roll for a police alert (the message and position are made here).
function Drugs.Alert(src, key)
    if math.random(1, 100) > Config.PoliceCallChance then return false end
    TriggerEvent(Config.PoliceAlertEvent, src, Lang:t(key), Drugs.Coords(src))
    return true
end

-- ── Dealers ────────────────────────────────────────────────────────────────

local function hour()
    if GetResourceState('vanta-weathersync') ~= 'started' then return nil end
    local ok, h = pcall(function() return exports['vanta-weathersync']:getTime() end)
    return ok and tonumber(h) or nil
end

--- Is the dealer home at the server's game hour? (Without vanta-weathersync they always are.)
function Drugs.DealerHome(dealer)
    local h = hour()
    if not h then return true end
    local min, max = dealer.time.min, dealer.time.max
    if max < min then return h >= min or h <= max end
    return h >= min and h <= max
end

local function addDealer(key, name, coords, time, createdby, db)
    Dealers[key] = {
        key = key, name = name, createdby = createdby, db = db,
        coords = vector3(coords.x + 0.0, coords.y + 0.0, coords.z + 0.0),
        time = { min = tonumber(time and time.min) or 0, max = tonumber(time and time.max) or 23 },
    }
    Stock[key] = {}
    for i, p in ipairs(Config.Products) do Stock[key][i] = p.amount end
end

--- What clients get: names, positions and hours, nothing else.
function Drugs.PublicDealers()
    local list = {}
    for key, d in pairs(Dealers) do
        list[key] = { name = d.name, coords = { x = d.coords.x, y = d.coords.y, z = d.coords.z }, time = d.time }
    end
    return list
end

local function refreshDealers() TriggerClientEvent('vanta-drugs:client:RefreshDealers', -1, Drugs.PublicDealers()) end

--- The dealer `key` if src is at their door.
local function dealerAt(src, key)
    local dealer = type(key) == 'string' and Dealers[key]
    if not dealer or not Drugs.Near(src, dealer.coords, Config.DealerDistance) then return nil end
    return dealer
end

for key, d in pairs(Config.Dealers) do addDealer(key, d.name, d.coords, d.time, 'config', false) end

CreateThread(function()
    local ok, err = exports['vanta-core']:ExecuteSqlFile(GetCurrentResourceName(), 'vanta-drugs.sql')
    if not ok then print(('^1vanta-drugs: database setup failed: %s^0'):format(tostring(err))) return end
    for _, row in ipairs(MySQL.query.await('SELECT name, coords, time, createdby FROM dealers') or {}) do
        local coords, time = json.decode(row.coords or 'null'), json.decode(row.time or 'null')
        if coords and coords.x then addDealer(row.name, row.name, coords, time, row.createdby, true) end
    end
    refreshDealers()
end)

Core.Functions.CreateCallback('vanta-drugs:server:RequestConfig', function(_, cb)
    cb(Drugs.PublicDealers())
end)

-- Knocking: the dealer answers if they're home at this hour.
Core.Functions.CreateCallback('vanta-drugs:server:Knock', function(source, cb, key)
    local dealer = dealerAt(source, key)
    cb(dealer ~= nil and Drugs.DealerHome(dealer))
end)

-- ── Dealer shop ────────────────────────────────────────────────────────────

local function shopName(src) return 'vantadrugs_' .. src end

--- Opens the dealer's shop for src: only the products their rep allows, with the stock that's left.
function Drugs.OpenShop(src, key)
    local Player = Core.Functions.GetPlayer(src)
    local dealer = dealerAt(src, key)
    if not Player or not dealer or not Drugs.DealerHome(dealer) then return false end
    local rep = Player.Functions.GetRep('dealer') or 0
    local items = {}
    for i, p in ipairs(Config.Products) do
        if rep >= (p.minrep or 0) and (Stock[key][i] or 0) > 0 then
            items[#items + 1] = { name = p.name, price = p.price, amount = Stock[key][i], info = {} }
        end
    end
    if #items == 0 then Drugs.Notify(src, 'error.item_unavailable', 'error') return false end
    local name = shopName(src)
    ShopDealer[name] = key
    Drugs.Inv():CreateShop({ name = name, label = dealer.name, coords = dealer.coords, items = items })
    Drugs.Inv():OpenShop(src, name)
    return true
end

local function productIndex(item)
    for i, p in ipairs(Config.Products) do if p.name == item then return i end end
end

-- vanta-inventory calls hooks as (shopType, data); take whichever argument is the table.
local function hookData(a, b) if type(a) == 'table' then return a end return type(b) == 'table' and b or nil end

--- Before a purchase from one of our shops: the shared stock must cover it.
function Drugs.BeforeBuy(a, b)
    local data = hookData(a, b)
    local key = data and data.shop and ShopDealer[data.shop.name]
    if not key then return end
    local i = productIndex(data.item and data.item.name)
    local amount = tonumber(data.amount) or 0
    if not i or not Stock[key] or (Stock[key][i] or 0) < amount then return false end
end

--- After it: take it off the shared stock.
function Drugs.AfterBuy(a, b)
    local data = hookData(a, b)
    local key = data and data.shop and ShopDealer[data.shop.name]
    local i = key and productIndex(data.item and data.item.name)
    if i then Stock[key][i] = math.max(0, Stock[key][i] - (tonumber(data.amount) or 0)) end
end

local function setupShops()
    pcall(function()
        hooks.before = Drugs.Inv():AddHook('ItemBought', Drugs.BeforeBuy)
        hooks.after = Drugs.Inv():AddListener('ItemBought', Drugs.AfterBuy)
    end)
end

CreateThread(function()
    while GetResourceState('vanta-inventory') ~= 'started' do Wait(500) end
    setupShops()
end)

AddEventHandler('onResourceStart', function(resource)
    if resource == 'vanta-inventory' then SetTimeout(1000, setupShops) end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() or GetResourceState('vanta-inventory') ~= 'started' then return end
    pcall(function()
        if hooks.before then Drugs.Inv():RemoveHook('ItemBought', hooks.before) end
        if hooks.after then Drugs.Inv():RemoveListener('ItemBought', hooks.after) end
    end)
end)

RegisterNetEvent('vanta-drugs:server:dealerShop', function(key)
    Drugs.OpenShop(source, key)
end)

-- ── Deliveries ─────────────────────────────────────────────────────────────

local function citizenid(src)
    local Player = Core.Functions.GetPlayer(src)
    return Player and Player.PlayerData.citizenid, Player
end

local function text(src, dealer, message)
    local Player = Core.Functions.GetPlayer(src)
    local phone = Player and Player.PlayerData.charinfo and Player.PlayerData.charinfo.phone
    if phone and GetResourceState('vanta-phone') == 'started' then
        pcall(function() exports['vanta-phone']:SendText(dealer, phone, message) end)
    else
        Core.Functions.Notify(src, message, 'primary', 8000)
    end
end

--- The delivery the player is on (for the client after a reconnect), without the payout.
local function publicDelivery(d)
    if not d then return nil end
    return { dealer = d.dealer, label = d.label, coords = { x = d.coords.x, y = d.coords.y, z = d.coords.z },
        item = d.item, itemLabel = Drugs.Label(d.item), amount = d.amount, left = math.max(0, d.deadline - os.time()) }
end

--- A delivery job from a dealer: the server picks the item (by rep), the amount and the place, and hands over
--- the goods. Returns the public part of it, or nil and an error key.
function Drugs.RequestDelivery(src, key)
    local cid, Player = citizenid(src)
    local dealer = dealerAt(src, key)
    if not cid or not dealer then return nil end
    if not Drugs.DealerHome(dealer) then return nil, 'info.no_one_home' end
    local old = Deliveries[cid]
    if old and os.time() > old.deadline + Config.DeliveryTime then
        -- a job that was never dropped off: forgotten, and it costs rep
        Deliveries[cid] = nil
        Player.Functions.RemoveRep('dealer', Config.DeliveryRepLoss)
    end
    if Deliveries[cid] then return nil, 'error.pending_delivery' end
    if lastRequest[src] and os.time() - lastRequest[src] < Config.DeliveryRequestCooldown then return nil, 'error.too_soon' end
    lastRequest[src] = os.time()

    local rep = Player.Functions.GetRep('dealer') or 0
    local choices = {}
    for _, it in ipairs(Config.DeliveryItems) do
        if (it.minrep or 0) <= rep then choices[#choices + 1] = it end
    end
    if #choices == 0 then return nil, 'error.delivery_fail' end
    local pick = choices[math.random(1, #choices)]

    local places = {}
    local here = Drugs.Coords(src)
    for _, loc in ipairs(Config.DeliveryLocations) do
        if not Config.NearbyDeliveries or (here and #(here - loc.coords) <= Config.DeliveryWithin) then places[#places + 1] = loc end
    end
    if #places == 0 then return nil, 'error.delivery_fail' end
    local place = places[math.random(1, #places)]
    local amount = math.random(Config.DeliveryAmount.min, Config.DeliveryAmount.max)

    if not Drugs.Give(src, pick.item, amount, nil, 'vanta-drugs:delivery') then return nil, 'error.cant_carry' end
    local d = {
        dealer = dealer.name, item = pick.item, amount = amount, payout = pick.payout,
        label = place.label, coords = place.coords, deadline = os.time() + Config.DeliveryTime,
    }
    Deliveries[cid] = d
    if Config.Debug then print(('vanta-drugs: %s -> %s'):format(cid, place.label)) end
    SetTimeout(2000, function()
        text(src, dealer.name, Lang:t('info.delivery_info_email', { itemAmount = amount, itemLabel = Drugs.Label(pick.item), location = place.label }))
    end)
    return publicDelivery(d)
end

Core.Functions.CreateCallback('vanta-drugs:server:RequestDelivery', function(source, cb, key)
    local d, err = Drugs.RequestDelivery(source, key)
    if err then Drugs.Notify(source, err, 'error') end
    cb(d)
end)

Core.Functions.CreateCallback('vanta-drugs:server:GetDelivery', function(source, cb)
    local cid = citizenid(source)
    cb(cid and publicDelivery(Deliveries[cid]) or nil)
end)

--- Starts the drop-off at the server's destination. Returns the time it takes, or nil.
function Drugs.StartDrop(src)
    local cid = citizenid(src)
    local d = cid and Deliveries[cid]
    if not d or pending[src] or not Drugs.Near(src, d.coords, Config.DropDistance) then return nil end
    pending[src] = { startedAt = Drugs.Now(), duration = Config.DeliveryDropTime }
    Drugs.Alert(src, 'info.suspicious_alert')
    return Config.DeliveryDropTime
end

local function pay(src, Player, amount)
    amount = math.floor(amount)
    if amount <= 0 then return end
    if Config.UseMarkedBills then
        Drugs.Give(src, 'markedbills', 1, { worth = amount }, 'vanta-drugs:delivery')
    else
        Player.Functions.AddMoney('cash', amount, 'vanta-drugs:delivery')
    end
end

--- Finishes it: after the time, still at the spot. On time and the right amount pays in full; the server's
--- clock decides "on time", and it counts what's really in the inventory.
function Drugs.FinishDrop(src)
    local p = pending[src]
    pending[src] = nil
    local cid, Player = citizenid(src)
    local d = cid and Deliveries[cid]
    if not p or not d then return false end
    if Drugs.Now() - p.startedAt < p.duration - 300 then return false end
    if not Drugs.Near(src, d.coords, Config.DropDistance + 1.0) then return false end

    local have = math.min(Drugs.Count(src, d.item), d.amount)
    local onTime = os.time() <= d.deadline
    local outcome
    if have <= 0 then
        -- nothing to hand over: the job stays open (until it's late) so they can fetch the goods
        Drugs.Notify(src, 'error.order_not_right', 'error')
        return false
    end
    if not Drugs.Take(src, d.item, have, 'vanta-drugs:delivery') then return false end
    Deliveries[cid] = nil

    local payout = d.payout * have
    if onTime and have == d.amount then
        local cops = Core.Functions.GetDutyCount('police') or 0
        if cops > 0 then payout = payout * cops * Config.PoliceDeliveryModifier end
        outcome = 'perfect'
        Drugs.Notify(src, 'success.order_delivered', 'success')
    elseif onTime then
        payout = payout / Config.WrongAmountFee
        outcome = 'bad'
        Drugs.Notify(src, 'error.order_not_right', 'error')
    else
        payout = payout / Config.OverdueDeliveryFee
        outcome = 'late'
        Drugs.Notify(src, 'error.too_late', 'error')
    end
    pay(src, Player, payout)
    if outcome == 'perfect' then Player.Functions.AddRep('dealer', Config.DeliveryRepGain)
    else Player.Functions.RemoveRep('dealer', Config.DeliveryRepLoss) end
    SetTimeout(math.random(5000, 10000), function()
        text(src, d.dealer, Lang:t('info.' .. outcome .. '_delivery', { dealerName = d.dealer }))
    end)
    return true, outcome
end

Core.Functions.CreateCallback('vanta-drugs:server:StartDrop', function(source, cb)
    cb(Drugs.StartDrop(source))
end)

RegisterNetEvent('vanta-drugs:server:FinishDrop', function()
    local src = source
    if Drugs.FinishDrop(src) then TriggerClientEvent('vanta-drugs:client:DeliveryDone', src) end
end)

RegisterNetEvent('vanta-drugs:server:CancelDrop', function() pending[source] = nil end)

AddEventHandler('playerDropped', function()
    pending[source], lastRequest[source] = nil, nil
    ShopDealer[shopName(source)] = nil
end)

-- ── Commands ───────────────────────────────────────────────────────────────

Core.Commands.Add('newdealer', Lang:t('info.newdealer_command_desc'), {
    { name = Lang:t('info.newdealer_command_help1_name'), help = Lang:t('info.newdealer_command_help1_help') },
    { name = Lang:t('info.newdealer_command_help2_name'), help = Lang:t('info.newdealer_command_help2_help') },
    { name = Lang:t('info.newdealer_command_help3_name'), help = Lang:t('info.newdealer_command_help3_help') },
}, true, function(source, args)
    local Player = Core.Functions.GetPlayer(source)
    local name = tostring(args[1] or ''):sub(1, 50)
    local min, max = math.tointeger(tonumber(args[2])), math.tointeger(tonumber(args[3]))
    if not Player or name == '' or not min or not max or min < 0 or min > 23 or max < 0 or max > 23 then
        return Drugs.Notify(source, 'error.invalid_dealer', 'error')
    end
    if Dealers[name] then return Drugs.Notify(source, 'error.dealer_already_exists', 'error') end
    local c = Drugs.Coords(source)
    local time = { min = min, max = max }
    MySQL.insert.await('INSERT INTO dealers (name, coords, time, createdby) VALUES (?, ?, ?, ?)',
        { name, json.encode({ x = c.x, y = c.y, z = c.z }), json.encode(time), Player.PlayerData.citizenid })
    addDealer(name, name, c, time, Player.PlayerData.citizenid, true)
    refreshDealers()
    Drugs.Notify(source, 'success.dealer_created', 'success', { dealerName = name })
end, 'admin')

Core.Commands.Add('deletedealer', Lang:t('info.deletedealer_command_desc'), {
    { name = Lang:t('info.deletedealer_command_help1_name'), help = Lang:t('info.deletedealer_command_help1_help') },
}, true, function(source, args)
    local name = tostring(args[1] or '')
    local dealer = Dealers[name]
    if not dealer or not dealer.db then
        return Drugs.Notify(source, 'error.dealer_not_exists_command', 'error', { dealerName = name })
    end
    MySQL.query.await('DELETE FROM dealers WHERE name = ?', { name })
    Dealers[name], Stock[name] = nil, nil
    refreshDealers()
    Drugs.Notify(source, 'success.dealer_deleted', 'success', { dealerName = name })
end, 'admin')

Core.Commands.Add('dealers', Lang:t('info.dealers_command_desc'), {}, false, function(source)
    local names = {}
    for _, d in pairs(Dealers) do names[#names + 1] = d.name end
    table.sort(names)
    if #names == 0 then return Drugs.Notify(source, 'error.no_dealers', 'error') end
    -- plain text: dealer names come from players with admin rights, but are never put into HTML
    TriggerClientEvent('chat:addMessage', source, { color = { 255, 255, 255 }, multiline = true,
        args = { Lang:t('info.list_dealers_title'), table.concat(names, ', ') } })
end, 'admin')

Core.Commands.Add('dealergoto', Lang:t('info.dealergoto_command_desc'), {
    { name = Lang:t('info.dealergoto_command_help1_name'), help = Lang:t('info.dealergoto_command_help1_help') },
}, true, function(source, args)
    local dealer = Dealers[tostring(args[1] or '')]
    if not dealer then return Drugs.Notify(source, 'error.dealer_not_exists', 'error') end
    SetEntityCoords(GetPlayerPed(source), dealer.coords.x, dealer.coords.y, dealer.coords.z, false, false, false, false)
    Drugs.Notify(source, 'success.teleported_to_dealer', 'success', { dealerName = dealer.name })
end, 'admin')

-- ── Exports ────────────────────────────────────────────────────────────────

exports('GetDealers', Drugs.PublicDealers)

Drugs.Dealers, Drugs.Stock, Drugs.Deliveries = Dealers, Stock, Deliveries -- for the tests
