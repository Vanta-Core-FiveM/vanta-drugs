-- Corner selling to NPCs. The client points at a ped it sees; the server checks it is a real NPC close to the
-- seller that hasn't been asked before, then rolls everything: interested or not, which of the seller's drugs,
-- how many bags, the price, a lowball, a robbery and the police call.

local corner = {}  -- [src] = { origin = vector3, offer = {...}, lastApproach, lastSale }
local Used = {}    -- [netId] = expiry (os.time): NPCs that were already asked
local Stolen = {}  -- [netId] = { item, amount, expires }: bags a robber ran off with

local function isPlayerPed(ped)
    for _, id in ipairs(GetPlayers()) do
        if GetPlayerPed(id) == ped then return true end
    end
    return false
end

--- The ped for netId if it is a living NPC within `distance` of src.
local function npc(src, netId, distance, allowDead)
    if type(netId) ~= 'number' then return nil end
    local ped = NetworkGetEntityFromNetworkId(netId)
    if not ped or ped == 0 or not DoesEntityExist(ped) or GetEntityType(ped) ~= 1 then return nil end
    if isPlayerPed(ped) then return nil end
    if not allowDead and GetEntityHealth(ped) <= 0 then return nil end
    if not Drugs.Near(src, GetEntityCoords(ped), distance) then return nil end
    return ped
end

--- The drugs (from Config.DrugsPrice) the player carries.
function Drugs.Available(src)
    local list = {}
    for item in pairs(Config.DrugsPrice) do
        local n = Drugs.Count(src, item)
        if n > 0 then list[#list + 1] = { item = item, amount = n, label = Drugs.Label(item) } end
    end
    table.sort(list, function(a, b) return a.item < b.item end)
    return #list > 0 and list or nil
end

local function stop(src, key)
    corner[src] = nil
    if key then TriggerClientEvent('vanta-drugs:client:StopSelling', src, key) end
end

--- Starts corner selling where the player stands. Returns their drugs, or nil and an error key.
function Drugs.StartSelling(src)
    if not Core.Functions.GetPlayer(src) then return nil end
    if (Core.Functions.GetDutyCount('police') or 0) < Config.MinimumDrugSalePolice then return nil, 'error.not_enough_police' end
    if Drugs.InVehicle(src) then return nil, 'error.in_vehicle' end
    local drugs = Drugs.Available(src)
    if not drugs then return nil, 'error.has_no_drugs' end
    corner[src] = { origin = Drugs.Coords(src) }
    return drugs
end

--- The seller, if they're still selling on their corner.
local function seller(src)
    local c = corner[src]
    if not c then return nil end
    if not Drugs.Near(src, c.origin, Config.CornerRadius) then
        stop(src, 'error.too_far_away')
        return nil
    end
    return c
end

--- The client asks an NPC. Returns what the client should show: nil (not interested),
--- { robbed = true, ... } or an offer { amount, label, price }.
function Drugs.Approach(src, netId)
    local c = seller(src)
    if not c then return nil end
    local t = Drugs.Now()
    if c.offer and not c.offer.startedAt and t - c.offer.at > Config.OfferTimeout then c.offer = nil end
    if c.offer then return nil end
    if c.lastApproach and t - c.lastApproach < Config.ApproachCooldown then return nil end
    c.lastApproach = t

    local ped = npc(src, netId, Config.BuyerDistance)
    if not ped then return nil end
    local nowS = os.time()
    if Used[netId] and Used[netId] > nowS then return nil end
    Used[netId] = nowS + Config.PedMemory * 60

    if math.random(1, 100) <= Config.SuccessChance then return nil end -- not interested
    local drugs = Drugs.Available(src)
    if not drugs then stop(src, 'error.no_drugs_left') return nil end
    local drug = drugs[math.random(1, #drugs)]
    local amount = math.random(1, drug.amount)
    if amount > Config.MaxBags then amount = math.random(math.min(9, Config.MaxBags), Config.MaxBags) end

    if math.random(1, 100) <= Config.RobberyChance then
        -- the buyer grabs the bags and runs: they're gone now, and can be taken back off the robber's body
        if not Drugs.Take(src, drug.item, amount, 'vanta-drugs:robbed') then return nil end
        Stolen[netId] = { item = drug.item, amount = amount, expires = nowS + 600 }
        Drugs.Notify(src, 'info.has_been_robbed', 'error', { bags = amount, drugType = drug.label })
        TriggerClientEvent('vanta-drugs:client:refreshAvailableDrugs', src, Drugs.Available(src))
        return { robbed = true, netId = netId, amount = amount, label = drug.label }
    end

    local per = Config.DrugsPrice[drug.item]
    local price = math.random(per.min, per.max) * amount
    if math.random(1, 100) <= Config.ScamChance then price = math.random(Config.ScamPrice.min, Config.ScamPrice.max) * amount end
    c.offer = { netId = netId, item = drug.item, label = drug.label, amount = amount, price = price, at = t }
    return { netId = netId, amount = amount, label = drug.label, price = price }
end

--- The seller takes the offer: the hand-off starts. Returns how long it takes, or nil.
function Drugs.Accept(src)
    local c = seller(src)
    local o = c and c.offer
    if not o or o.startedAt then return nil end
    if Drugs.Now() - o.at > Config.OfferTimeout then c.offer = nil return nil end
    if Drugs.InVehicle(src) then return nil, 'error.in_vehicle' end
    if not npc(src, o.netId, Config.SellDistance) then return nil, 'error.buyer_left' end
    o.startedAt = Drugs.Now()
    return Config.SaleTime
end

--- The hand-off is done: the server pays its own price, for bags it removes itself.
function Drugs.FinishSale(src)
    local c = seller(src)
    local o = c and c.offer
    if not o or not o.startedAt then return false end
    c.offer = nil
    local t = Drugs.Now()
    if t - o.startedAt < Config.SaleTime - 300 then return false end
    if c.lastSale and t - c.lastSale < Config.SaleCooldown then return false end
    if Drugs.InVehicle(src) or not npc(src, o.netId, Config.SellDistance + 1.0) then return false end
    if not Drugs.Take(src, o.item, o.amount, 'vanta-drugs:cornerselling') then
        Drugs.Notify(src, 'error.no_drugs_left', 'error')
        return false
    end
    c.lastSale = t
    local Player = Core.Functions.GetPlayer(src)
    Player.Functions.AddMoney('cash', o.price, 'vanta-drugs:cornerselling')
    Drugs.Notify(src, 'success.offer_accepted', 'success')
    Drugs.Alert(src, 'info.drug_deal_alert')
    local left = Drugs.Available(src)
    TriggerClientEvent('vanta-drugs:client:refreshAvailableDrugs', src, left)
    if not left then stop(src) end
    return true
end

function Drugs.Decline(src)
    if corner[src] then corner[src].offer = nil end
end

--- Taking the bags back off a robber's body.
function Drugs.Recover(src, netId)
    local s = Stolen[netId]
    if not s or s.expires < os.time() then Stolen[netId] = nil return false end
    local ped = npc(src, netId, 3.0, true)
    if not ped or GetEntityHealth(ped) > 0 then return false end
    Stolen[netId] = nil
    return Drugs.Give(src, s.item, s.amount, nil, 'vanta-drugs:recovered')
end

Core.Functions.CreateCallback('vanta-drugs:server:StartSelling', function(source, cb)
    local drugs, err = Drugs.StartSelling(source)
    if err then Drugs.Notify(source, err, 'error', { polices = Config.MinimumDrugSalePolice }) end
    cb(drugs)
end)

RegisterNetEvent('vanta-drugs:server:StopSelling', function() corner[source] = nil end)

Core.Functions.CreateCallback('vanta-drugs:server:Approach', function(source, cb, netId)
    cb(Drugs.Approach(source, netId))
end)

Core.Functions.CreateCallback('vanta-drugs:server:Accept', function(source, cb)
    local duration, err = Drugs.Accept(source)
    if err then Drugs.Notify(source, err, 'error') end
    cb(duration)
end)

RegisterNetEvent('vanta-drugs:server:FinishSale', function() Drugs.FinishSale(source) end)
RegisterNetEvent('vanta-drugs:server:Decline', function() Drugs.Decline(source) end)
RegisterNetEvent('vanta-drugs:server:Recover', function(netId) Drugs.Recover(source, netId) end)

AddEventHandler('playerDropped', function() corner[source] = nil end)

-- Forget NPCs and stolen bags after a while (network ids get reused)
CreateThread(function()
    while true do
        Wait(60000)
        local t = os.time()
        for id, untilT in pairs(Used) do if untilT <= t then Used[id] = nil end end
        for id, s in pairs(Stolen) do if s.expires <= t then Stolen[id] = nil end end
    end
end)

Drugs.Corner, Drugs.Used, Drugs.Stolen = corner, Used, Stolen -- for the tests
