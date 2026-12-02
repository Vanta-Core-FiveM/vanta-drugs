-- Corner selling. This side finds NPCs nearby and plays the scene; the server decides whether they buy,
-- what, for how much, whether they rob you, and pays.

local selling = false
local asked = {}      -- [ped] = true: NPCs this client already pointed out (the server keeps the real list)
local offer = nil     -- { ped, netId, amount, label, price }
local robber = nil    -- { ped, netId }
local available = {}

local function notify(key, kind, subs) Core.Functions.Notify(Lang:t(key, subs), kind) end

local function release(ped)
    if not ped or not DoesEntityExist(ped) then return end
    SetPedKeepTask(ped, false)
    SetEntityAsNoLongerNeeded(ped)
    ClearPedTasks(ped)
end

local function netIdOf(ped)
    if not NetworkGetEntityIsNetworked(ped) then NetworkRegisterEntityAsNetworked(ped) end
    local timeout = GetGameTimer() + 1000
    while not NetworkGetEntityIsNetworked(ped) and GetGameTimer() < timeout do Wait(0) end
    if not NetworkGetEntityIsNetworked(ped) then return nil end
    return PedToNet(ped)
end

local function closestBuyer()
    local me = PlayerPedId()
    local here = GetEntityCoords(me)
    local best, bestDist
    for _, ped in ipairs(GetGamePool('CPed')) do
        if ped ~= me and not asked[ped] and not IsPedAPlayer(ped) and not IsPedInAnyVehicle(ped, false)
            and not IsPedDeadOrDying(ped, true) and GetPedType(ped) ~= 28 then
            local d = #(GetEntityCoords(ped) - here)
            if d < Config.BuyerDistance and (not bestDist or d < bestDist) then best, bestDist = ped, d end
        end
    end
    return best
end

local function clearOffer(decline)
    if not offer then return end
    if decline then TriggerServerEvent('vanta-drugs:server:Decline') end
    if Config.UseTarget then exports['vanta-target']:RemoveTargetEntity(offer.ped) end
    exports['vanta-core']:HideText()
    release(offer.ped)
    offer = nil
end

local function stopSelling(key)
    if not selling then return end
    selling = false
    clearOffer(true)
    LocalPlayer.state:set('inv_busy', false, true)
    TriggerServerEvent('vanta-drugs:server:StopSelling')
    notify(key or 'info.stopped_selling_drugs', key and 'error' or 'primary')
end

-- ── The deal ───────────────────────────────────────────────────────────────

local function accept()
    local o = offer
    if not o then return end
    if Config.UseTarget then exports['vanta-target']:RemoveTargetEntity(o.ped) end
    exports['vanta-core']:HideText()
    if IsPedInAnyVehicle(PlayerPedId(), false) then notify('error.in_vehicle', 'error') return clearOffer(true) end
    local duration = Core.Functions.TriggerCallback('vanta-drugs:server:Accept')
    if not duration then return clearOffer(true) end
    Util.Progress({ name = 'cornerSelling', label = Lang:t('info.selling_to_ped'), duration = duration, canCancel = false, disableMovement = true }, function()
        TriggerServerEvent('vanta-drugs:server:FinishSale')
        if Util.LoadAnimDict('gestures@f@standing@casual') then
            TaskPlayAnim(PlayerPedId(), 'gestures@f@standing@casual', 'gesture_point', 3.0, 3.0, -1, 49, 0, false, false, false)
            Wait(650)
            ClearPedTasks(PlayerPedId())
        end
        clearOffer(false)
    end, function() clearOffer(true) end)
end

local function decline()
    notify('error.offer_declined', 'error')
    clearOffer(true)
end

local function walkTo(ped, speed)
    local timeout = GetGameTimer() + 20000
    while DoesEntityExist(ped) and not IsPedDeadOrDying(ped, true) and GetGameTimer() < timeout do
        local here = GetEntityCoords(PlayerPedId())
        if #(GetEntityCoords(ped) - here) <= 1.5 then return true end
        TaskGoStraightToCoord(ped, here.x, here.y, here.z, speed, -1, 0.0, 0.0)
        Wait(250)
    end
    return false
end

local function showOffer(ped, r)
    offer = { ped = ped, netId = r.netId, amount = r.amount, label = r.label, price = r.price }
    SetEntityAsMissionEntity(ped, true, true)
    ClearPedTasks(ped)
    if not walkTo(ped, 1.2) then return clearOffer(true) end
    TaskLookAtEntity(ped, PlayerPedId(), 5500.0, 2048, 3)
    TaskTurnPedToFaceEntity(ped, PlayerPedId(), 5500)
    TaskStartScenarioInPlace(ped, 'WORLD_HUMAN_STAND_IMPATIENT_UPRIGHT', 0, false)
    local subs = { bags = r.amount, drugLabel = r.label, randomPrice = r.price }
    if Config.UseTarget then
        exports['vanta-target']:AddTargetEntity(ped, {
            options = {
                { icon = 'fas fa-hand-holding-dollar', label = Lang:t('info.target_drug_offer', subs), action = accept },
                { icon = 'fas fa-x', label = Lang:t('info.target_decline'), action = decline },
            },
            distance = 1.5,
        })
    else
        exports['vanta-core']:DrawText(Lang:t('info.drug_offer', subs), 'left')
    end
    CreateThread(function()
        while offer and offer.ped == ped do
            local far = #(GetEntityCoords(ped) - GetEntityCoords(PlayerPedId())) > Config.SellDistance
            if far or IsPedDeadOrDying(ped, true) then clearOffer(true) break end
            if not Config.UseTarget then
                if IsControlJustPressed(0, 38) then accept() break end   -- E
                if IsControlJustPressed(0, 47) then decline() break end  -- G
            end
            Wait(0)
        end
    end)
end

-- ── Robbery: the buyer runs off with the bags; they can be taken back off his body ──

local function search()
    local r = robber
    if not r then return end
    robber = nil
    if Config.UseTarget then exports['vanta-target']:RemoveTargetEntity(r.ped) end
    exports['vanta-core']:HideText()
    local me = PlayerPedId()
    if Util.LoadAnimDict('pickup_object') then TaskPlayAnim(me, 'pickup_object', 'pickup_low', 8.0, -8.0, -1, 1, 0, false, false, false) end
    Wait(2000)
    ClearPedTasks(me)
    TriggerServerEvent('vanta-drugs:server:Recover', r.netId)
end

local function robbery(ped, r)
    robber = { ped = ped, netId = r.netId }
    SetEntityAsMissionEntity(ped, true, true)
    ClearPedTasks(ped)
    walkTo(ped, 15.0)
    TaskSmartFleePed(ped, PlayerPedId(), 500.0, -1, false, false)
    if Config.UseTarget then
        exports['vanta-target']:AddTargetEntity(ped, {
            options = { { icon = 'fas fa-magnifying-glass', label = Lang:t('info.search_ped'), action = search, canInteract = function(e) return IsEntityDead(e) end } },
            distance = 1.5,
        })
    end
    CreateThread(function()
        local shown = false
        while robber and robber.ped == ped do
            if not DoesEntityExist(ped) or #(GetEntityCoords(ped) - GetEntityCoords(PlayerPedId())) > 100.0 then
                if Config.UseTarget then exports['vanta-target']:RemoveTargetEntity(ped) end
                release(ped)
                robber = nil
                break
            end
            if not Config.UseTarget then
                local close = IsEntityDead(ped) and #(GetEntityCoords(ped) - GetEntityCoords(PlayerPedId())) < 1.5
                if close ~= shown then
                    shown = close
                    if close then exports['vanta-core']:DrawText(Lang:t('info.pick_up_button'), 'left') else exports['vanta-core']:HideText() end
                end
                if close and IsControlJustReleased(0, 38) then search() break end
            end
            Wait(shown and 0 or 250)
        end
    end)
end

-- ── Selling ────────────────────────────────────────────────────────────────

local function startSelling()
    if IsPedInAnyVehicle(PlayerPedId(), false) then return notify('error.in_vehicle', 'error') end
    local drugs = Core.Functions.TriggerCallback('vanta-drugs:server:StartSelling')
    if not drugs then return end
    available = drugs
    selling = true
    LocalPlayer.state:set('inv_busy', true, true)
    notify('info.started_selling_drugs')
    CreateThread(function()
        while selling do
            if not offer then
                local ped = closestBuyer()
                if ped then
                    asked[ped] = true
                    local netId = netIdOf(ped)
                    local r = netId and Core.Functions.TriggerCallback('vanta-drugs:server:Approach', netId)
                    if r and r.robbed then
                        CreateThread(function() robbery(ped, r) end)
                    elseif r and selling then
                        CreateThread(function() showOffer(ped, r) end)
                    end
                    Wait(Config.ApproachCooldown)
                end
            end
            Wait(1000)
        end
    end)
end

local function toggle()
    if selling then stopSelling() else startSelling() end
end

RegisterCommand('cornersell', toggle, false)
RegisterNetEvent('vanta-drugs:client:cornerselling', toggle)
RegisterNetEvent('qb-drugs:client:cornerselling', toggle) -- the name radial menus use

RegisterNetEvent('vanta-drugs:client:StopSelling', function(key) stopSelling(key) end)

RegisterNetEvent('vanta-drugs:client:refreshAvailableDrugs', function(items)
    available = items or {}
    if #available == 0 and selling then stopSelling('error.no_drugs_left') end
end)

RegisterNetEvent('Vanta:Client:OnPlayerUnload', function()
    if selling then stopSelling() end
end)
