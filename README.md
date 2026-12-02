# vanta-drugs

Corner selling, dealers and drug deliveries for [Vanta Core](https://github.com/Vanta-Core-FiveM/vanta-core).
Forked from qb-drugs.

- **Corner selling:** `/cornersell` (or the `qb-drugs:client:cornerselling` event radial menus use) starts selling
  where you stand. Nearby NPCs come over with an offer for some of the drugs you carry; accept or decline. Some
  lowball you, some grab the bags and run (take them back off the robber's body). Each sale can alert the police.
  Wander more than 10 m off your corner and you stop.
- **Dealers:** knock on a dealer's door during their hours. They sell from a shop (what you see depends on your
  `dealer` rep, and the stock is shared) or give you a delivery job: carry the goods to a drop-off before the time
  runs out. A good delivery raises your rep; a late or short one lowers it and pays less. Police on duty raise
  the payout. The dealer texts you through vanta-phone.
- **Admin:** `/newdealer [name] [from] [to]` places a dealer where you stand (hours 0-23), `/deletedealer [name]`,
  `/dealers`, `/dealergoto [name]`. Dealers can also be set in `config.lua`.

## Requirements

- [vanta-core](https://github.com/Vanta-Core-FiveM/vanta-core) and [oxmysql](https://github.com/overextended/oxmysql)
- [vanta-inventory](https://github.com/Vanta-Core-FiveM/vanta-inventory) (drugs, the dealer shop)
- Optional: [vanta-target](https://github.com/Vanta-Core-FiveM/vanta-target) (default; `setr UseTarget false` for
  [E] prompts), [vanta-policejob](https://github.com/Vanta-Core-FiveM/vanta-policejob) (alerts),
  [vanta-phone](https://github.com/Vanta-Core-FiveM/vanta-phone) (dealer texts),
  [vanta-weathersync](https://github.com/Vanta-Core-FiveM/vanta-weathersync) (dealer hours; without it dealers are
  always home)

## Installation

Put this folder in your `resources` directory and add, after `vanta-core` and `vanta-inventory`:

```cfg
ensure vanta-drugs
```

The `dealers` table is created on start (`vanta-drugs.sql`). It also answers to the `qb-drugs` name. Settings are
in `config.lua`.

### For other resources

```lua
exports['vanta-drugs']:GetDealers() -- server: { [key] = { name, coords, time } }
```

Radial menus can trigger the client event `qb-drugs:client:cornerselling` (or `vanta-drugs:client:cornerselling`)
to start or stop selling.

## Security

Clients only ask. The server:

- **Corner selling:** checks the buyer is a real, living NPC (a network entity that isn't a player) within 15 m of
  the seller, that it hasn't been asked before (it remembers each NPC for 30 minutes), and rate limits asking.
  It picks the drug from what the seller really carries, the number of bags, the price (from `Config.DrugsPrice`)
  and the lowball and robbery rolls. The hand-off is timed on the server; the buyer must still be close, the
  seller on their corner and out of a vehicle, and the bags must still be there. Only then are the bags taken and
  the server's price paid. The police alert is rolled on the server.
- **Robbery:** the server takes the bags and remembers which NPC took them; they can be recovered once, from
  that NPC's body, by someone standing next to it.
- **Dealers:** the server checks you're at the dealer's door and that they're home (game hour from
  vanta-weathersync). The shop is built from config for your rep, and a hook on vanta-inventory keeps purchases
  within the shared stock.
- **Deliveries:** the server picks the item (by rep), the amount and the drop-off, hands over the goods and keeps
  the job. The drop-off must be at the server's destination, is timed, and "on time" is the server's clock. It
  counts the goods in your inventory, takes them and pays from config.

### Changes from qb-drugs

- **Anyone could sell any amount at any price:** `qb-drugs:server:sellCornerDrugs` took the drug, amount and price
  from the client, with no buyer and no timing. A cheater could sell one bag for a million.
- **Free drugs from "robberies":** `qb-drugs:server:giveStealItems` gave whatever drug and amount a client named if
  it matched any entry in a global list of stolen drugs, from anywhere, with no robber.
- **Deliveries were decided by the client:** `qb-drugs:server:giveDeliveryItems` gave the item and amount the
  client named (free bricks), and `qb-drugs:server:successDelivery` paid a payout taken from the client's data,
  anywhere on the map, with the client saying whether it was on time.
- **Late, short deliveries paid for goods never taken:** it removed the full amount (which failed) and paid anyway.
- **Free money from the dealer shop:** `qb-drugs:server:updateDealerItems` "refunded" amount x price in cash when
  stock ran out, for an amount and item the client named, without checking anything was removed.
- **No police alert unless the client sent one**, and the police count was the client's (`police:SetCopCount`).
- NPCs could be sold to over and over by re-asking (only the client remembered them).
- Replaced: PolyZone (lib/zones.lua), the `progressbar` progress bar (lib/client.lua), qb-phone mail (vanta-phone
  texts), qb-target (vanta-target). No external scripts or CDNs.
- Fixed: the dealer list sent `products` with stock to every client; `/dealers` put admin-typed names into chat
  HTML; the `dealers` table had no unique name.

## Testing

```sh
lua tools/test_server.lua
```

Runs the server code against fake natives (165 checks: the old events are gone, buyer checks (players, distance,
dead, made-up ids, re-asking, rate limit), server prices and lowballs, the timed hand-off, robberies and
recovering the bags, leaving your corner, dealer hours and distance, the shop's rep filter and shared stock,
deliveries (destination, timing, late and short payouts, police bonus, rep), the admin commands and parameterised
SQL, the export, client files compiling and every text key).

## Credits

Based on qb-drugs by Kakarot and the QBCore Framework team; their history is kept in this repository's git log.

## License

GPL-3.0, like qb-drugs (see LICENSE).
