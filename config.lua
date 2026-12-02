Config = {}
Config.UseTarget = GetConvar('UseTarget', 'true') ~= 'false' and GetResourceState('vanta-target') ~= 'missing' -- vanta-target interactions (on by default; `setr UseTarget false` in server.cfg for [E] prompts)
Config.Debug = false

-- ── Police ─────────────────────────────────────────────────────────────────
Config.PoliceCallChance = 99       -- % chance a sale or a drop-off alerts the police (rolled on the server)
Config.PoliceAlertEvent = 'vanta-policejob:server:Alert'

-- ── Corner selling (/cornersell) ───────────────────────────────────────────
-- The server picks the buyer's drug, how many bags, the price and whether they rob you.
Config.MinimumDrugSalePolice = 0   -- Police on duty needed before NPCs will buy
Config.CornerRadius = 10.0         -- How far you can wander from where you started selling
Config.BuyerDistance = 15.0        -- How close an NPC must be to be asked
Config.SellDistance = 3.0          -- How close the buyer must be when the deal is done
Config.SuccessChance = 50          -- % chance an NPC isn't interested (qb's name for it, kept)
Config.ScamChance = 25             -- % chance the buyer offers a lowball price
Config.RobberyChance = 25          -- % chance the buyer grabs the bags and runs
Config.MaxBags = 15                -- Most bags in one sale
Config.SaleTime = 5000             -- ms the hand-off takes
Config.ApproachCooldown = 3000     -- ms between asking NPCs
Config.SaleCooldown = 4000         -- ms between two sales
Config.OfferTimeout = 60000        -- ms an offer stays open
Config.PedMemory = 30              -- minutes an NPC remembers you (won't buy again)

Config.DrugsPrice = {              -- price per bag
    weed_whitewidow = { min = 15, max = 24 },
    weed_ogkush     = { min = 15, max = 28 },
    weed_skunk      = { min = 15, max = 31 },
    weed_amnesia    = { min = 18, max = 34 },
    weed_purplehaze = { min = 18, max = 37 },
    weed_ak47       = { min = 18, max = 40 },
    crack_baggy     = { min = 18, max = 34 },
    cokebaggy       = { min = 18, max = 37 },
    meth            = { min = 18, max = 40 },
}
Config.ScamPrice = { min = 3, max = 10 } -- per bag, when the buyer lowballs

-- ── Dealers ────────────────────────────────────────────────────────────────
-- Dealers come from this table and from the `dealers` table (/newdealer). time = the hours they're home.
Config.Dealers = {
    -- ['sandy'] = { name = 'LiL Shady', coords = vector3(1894.4, 3895.88, 33.19), time = { min = 5, max = 23 } },
}
Config.DealerDistance = 3.0        -- How close to a dealer's door you must be (checked on the server)

-- What dealers sell. minrep: the `dealer` rep needed to see it. amount: stock (shared by everyone, resets on restart)
Config.Products = {
    { name = 'weed_whitewidow',      price = 15, amount = 150, minrep = 0 },
    { name = 'weed_skunk',           price = 15, amount = 150, minrep = 20 },
    { name = 'weed_purplehaze',      price = 15, amount = 150, minrep = 40 },
    { name = 'weed_ogkush',          price = 15, amount = 150, minrep = 60 },
    { name = 'weed_amnesia',         price = 15, amount = 150, minrep = 80 },
    { name = 'weed_whitewidow_seed', price = 15, amount = 150, minrep = 100 },
    { name = 'weed_skunk_seed',      price = 15, amount = 150, minrep = 120 },
    { name = 'weed_purplehaze_seed', price = 15, amount = 150, minrep = 140 },
    { name = 'weed_ogkush_seed',     price = 15, amount = 150, minrep = 160 },
    { name = 'weed_amnesia_seed',    price = 15, amount = 150, minrep = 180 },
}

-- ── Deliveries ─────────────────────────────────────────────────────────────
Config.UseMarkedBills = false      -- true: pay in marked bills, false: cash
Config.DeliveryRepGain = 1         -- rep gained for a good delivery
Config.DeliveryRepLoss = 1         -- rep lost for a wrong or late one
Config.PoliceDeliveryModifier = 2  -- payout x (police on duty x this), when any are on duty
Config.WrongAmountFee = 2          -- payout / this for the wrong amount
Config.OverdueDeliveryFee = 4      -- payout / this when late
Config.DeliveryTime = 600          -- seconds from asking for a delivery to being late (the server's clock)
Config.DeliveryDropTime = 3500     -- ms the drop-off takes
Config.DeliveryAmount = { min = 1, max = 3 }
Config.DeliveryRequestCooldown = 30 -- seconds between delivery requests
Config.NearbyDeliveries = false    -- only send players to locations within DeliveryWithin of where they are
Config.DeliveryWithin = 2000
Config.DropDistance = 3.0          -- How close to the drop-off you must be (checked on the server)

Config.DeliveryItems = {
    { item = 'weed_brick', minrep = 0, payout = 1000 },
    { item = 'coke_brick', minrep = 0, payout = 1000 },
}

Config.DeliveryLocations = {
    { label = 'Stripclub',      coords = vector3(106.24, -1280.32, 29.24) },
    { label = 'Vinewood Video', coords = vector3(223.98, 121.53, 102.76) },
    { label = 'Taxi',           coords = vector3(882.67, -160.26, 77.11) },
    { label = 'Resort',         coords = vector3(-1245.63, 376.21, 75.34) },
    { label = 'Bahama Mamas',   coords = vector3(-1383.1, -639.99, 28.67) },
}
