-- Dealers: knock on their door, buy from their shop, or take a delivery job. The server checks you're at the
-- door, that the dealer is home, picks the job and pays; this side draws the prompts and the route.

local dealers = {}       -- what the server sent: [key] = { name, coords, time }
local dealerZones = {}   -- prompt zones / target zone names
local delivery = nil     -- the job the server gave us (public part)
local dropZone = nil
local prompt = nil       -- the [E] action for the zone we're in

local function notify(key, kind, subs) Core.Functions.Notify(Lang:t(key, subs), kind) end

local function homeNow(d)
    local h = GetClockHours()
    if d.time.max < d.time.min then return h >= d.time.min or h <= d.time.max end
    return h >= d.time.min and h <= d.time.max
end

-- ── Delivery ───────────────────────────────────────────────────────────────

local function clearDrop()
    if dropZone then
        if Config.UseTarget then exports['vanta-target']:RemoveZone('vanta_drugs_drop') else Zones.Remove(dropZone) end
        dropZone = nil
    end
    if prompt == 'drop' then prompt = nil exports['vanta-core']:HideText() end
end

local function deliver()
    if not delivery then return end
    exports['vanta-core']:HideText()
    local duration = Core.Functions.TriggerCallback('vanta-drugs:server:StartDrop')
    if not duration then return end
    TaskStartScenarioInPlace(PlayerPedId(), 'PROP_HUMAN_BUM_BIN', 0, true)
    Util.Progress({ name = 'work_dropbox', label = Lang:t('info.delivering_products'), duration = duration, disableMovement = true, disableCarMovement = true }, function()
        ClearPedTasks(PlayerPedId())
        TriggerServerEvent('vanta-drugs:server:FinishDrop')
    end, function()
        ClearPedTasks(PlayerPedId())
        TriggerServerEvent('vanta-drugs:server:CancelDrop')
    end)
end

local function setDelivery(d)
    clearDrop()
    delivery = d
    if not d then return end
    local c = vector3(d.coords.x, d.coords.y, d.coords.z)
    SetNewWaypoint(c.x, c.y)
    notify('success.route_has_been_set', 'success')
    if Config.UseTarget then
        dropZone = { target = true }
        exports['vanta-target']:AddBoxZone('vanta_drugs_drop', c, 1.5, 1.5, { name = 'vanta_drugs_drop', heading = 0, minZ = c.z - 1, maxZ = c.z + 1 }, {
            options = { { icon = 'fas fa-user-secret', label = Lang:t('info.target_deliver'), action = deliver } },
            distance = 1.5,
        })
    else
        local zone
        zone = Zones.AddBox(c, 1.5, 1.5, { minZ = c.z - 1, maxZ = c.z + 1 }, function()
            if not delivery then return end
            prompt = 'drop'
            exports['vanta-core']:DrawText(Lang:t('info.deliver_items_button', { itemAmount = delivery.amount, itemLabel = delivery.itemLabel }), 'left')
        end, function()
            if prompt == 'drop' then prompt = nil exports['vanta-core']:HideText() end
        end)
        dropZone = zone
    end
end

RegisterNetEvent('vanta-drugs:client:DeliveryDone', function() setDelivery(nil) end)

-- ── Dealers ────────────────────────────────────────────────────────────────

local function requestDelivery(key)
    if delivery then return notify('error.pending_delivery', 'error') end
    notify('info.delivery_search', 'success')
    local d = Core.Functions.TriggerCallback('vanta-drugs:server:RequestDelivery', key)
    if not d then return end
    notify('info.sending_delivery_email', 'success')
    setDelivery(d)
end

local function openShop(key) TriggerServerEvent('vanta-drugs:server:dealerShop', key) end

local function knock(key)
    local d = dealers[key]
    if not d then return end
    exports['vanta-core']:HideText()
    TriggerServerEvent('InteractSound_SV:PlayOnSource', 'knock_door', 0.2)
    local me = PlayerPedId()
    if Util.LoadAnimDict('timetable@jimmy@doorknock@') then
        TaskPlayAnim(me, 'timetable@jimmy@doorknock@', 'knockdoor_idle', 3.0, 3.0, -1, 1, 0, false, false, false)
        Wait(3500)
        TaskPlayAnim(me, 'timetable@jimmy@doorknock@', 'exit', 3.0, 3.0, -1, 1, 0, false, false, false)
        Wait(1000)
        ClearPedTasks(me)
    end
    local home = Core.Functions.TriggerCallback('vanta-drugs:server:Knock', key)
    if not home then
        notify('info.no_one_home', 'error')
        if prompt and prompt.key == key then exports['vanta-core']:DrawText(Lang:t('info.knock_button'), 'left') end
        return
    end
    local me2 = Core.Functions.GetPlayerData()
    TriggerEvent('chat:addMessage', { color = { 255, 0, 0 }, multiline = true,
        args = { Lang:t('info.dealer_name', { dealerName = d.name }), Lang:t('info.fred_knock_message', { firstName = me2.charinfo and me2.charinfo.firstname or '' }) } })
    if prompt and prompt.key == key then
        prompt.home = true
        exports['vanta-core']:DrawText(Lang:t('info.other_dealers_button'), 'left')
    end
end

local function clearDealers()
    for _, z in ipairs(dealerZones) do
        if Config.UseTarget then exports['vanta-target']:RemoveZone(z) else Zones.Remove(z) end
    end
    dealerZones = {}
    if prompt and prompt.key then prompt = nil exports['vanta-core']:HideText() end
end

local function initDealers(list)
    clearDealers()
    dealers = list or {}
    if Config.UseTarget then while GetResourceState('vanta-target') ~= 'started' do Wait(100) end end
    for key, d in pairs(dealers) do
        local c = vector3(d.coords.x, d.coords.y, d.coords.z)
        if Config.UseTarget then
            local name = 'vanta_dealer_' .. key
            exports['vanta-target']:AddBoxZone(name, c, 1.5, 1.5, { name = name, heading = 0, minZ = c.z - 1, maxZ = c.z + 1 }, {
                options = {
                    { icon = 'fas fa-user-secret', label = Lang:t('info.target_request'), action = function() requestDelivery(key) end, canInteract = function() return homeNow(d) and not delivery end },
                    { icon = 'fas fa-user-secret', label = Lang:t('info.target_openshop'), action = function() openShop(key) end, canInteract = function() return homeNow(d) end },
                },
                distance = 1.5,
            })
            dealerZones[#dealerZones + 1] = name
        else
            local zone
            zone = Zones.AddBox(c, 1.5, 1.5, { minZ = c.z - 1, maxZ = c.z + 1 }, function()
                prompt = { key = key, home = false }
                exports['vanta-core']:DrawText(Lang:t('info.knock_button'), 'left')
            end, function()
                if prompt and prompt.key == key then prompt = nil exports['vanta-core']:HideText() end
            end)
            dealerZones[#dealerZones + 1] = zone
        end
    end
end

-- [E] / [G] for the prompt zones
CreateThread(function()
    while true do
        if prompt then
            if prompt == 'drop' then
                if IsControlJustPressed(0, 38) then deliver() end
            elseif not prompt.home then
                if IsControlJustPressed(0, 38) then knock(prompt.key) end
            else
                if IsControlJustPressed(0, 38) then openShop(prompt.key) end
                if IsControlJustPressed(0, 47) then
                    local key = prompt.key
                    prompt.home = false
                    exports['vanta-core']:HideText()
                    requestDelivery(key)
                end
            end
            Wait(0)
        else
            Wait(250)
        end
    end
end)

local function load()
    initDealers(Core.Functions.TriggerCallback('vanta-drugs:server:RequestConfig'))
    setDelivery(Core.Functions.TriggerCallback('vanta-drugs:server:GetDelivery'))
end

RegisterNetEvent('Vanta:Client:OnPlayerLoaded', function() SetTimeout(1000, load) end)
RegisterNetEvent('Vanta:Client:OnPlayerUnload', function() clearDealers() setDelivery(nil) end)
AddEventHandler('onClientResourceStart', function(resource)
    if resource == GetCurrentResourceName() and LocalPlayer.state.isLoggedIn then CreateThread(load) end
end)

RegisterNetEvent('vanta-drugs:client:RefreshDealers', function(list)
    if LocalPlayer.state.isLoggedIn then initDealers(list) end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    if Config.UseTarget and GetResourceState('vanta-target') == 'started' then clearDealers() clearDrop() end
end)
