# GoldHound

A World of Warcraft: Forever addon that sniffs out gold-making opportunities from
your own auction house scans. Every suggestion shows cost, profit after the
auction house cut, return on investment, and the item's sale rate.

## What it finds

| Tab | Category | What it means |
| --- | --- | --- |
| Opportunities | Flip | A single auction far below the item's market value. Buy, relist. |
| Opportunities | Reset | A commodity whose cheap listings all sit well under its price history, cost less than the gold you have, and sell fast enough to move within a week. Buy them all, relist at the historical price (capped at the proven sale price). Skipped when the price is steadily falling, since then the low price is the new market rather than a dip. |
| Opportunities | Snipe | An auction ending soon where the required bid is far below market value. |
| Opportunities | Vendor sell | An auction cheaper than what a vendor pays for it. |
| Opportunities | Disenchant | An auction worth more as enchanting materials. Only shown when one of your characters has enough Enchanting skill. |
| Opportunities | Recipe | A recipe on the AH that one of your characters can learn now (profession and skill checked) and whose product is profitable to craft. Shows crafts needed to pay the recipe back. |
| Opportunities | Vendor buy | Limited-stock vendor items and vendor recipes that resell for more on the AH. Unlimited vendor junk is deliberately excluded. |
| Crafting | Craft | Recipes your characters know whose product sells for more than the materials. Each material is costed at the cheapest of vendor, what the auction house charges right now (the cheapest current listings from the last scan or refresh), or crafting it yourself from another recipe you know (smelting your own bars, for example). The product is valued at market. When you already hold some of the materials across your characters, the **Mats/craft** cell shows the split as owned (green) + to buy = total, or the whole cost in green when you own everything for the craft. The tooltip lists how many of each reagent you have and how many crafts your stock covers. Owned materials are still costed at market, since you could sell them instead. |
| Restock | Restock | Items you have sold at least twice that are now scarce on the auction house. |
| Levelling | | The cheapest way to level a profession with the recipes a character already knows. Pick the character and profession, set a target skill (the current cap by default), and the plan lists which recipe to craft for each stretch of points, how many crafts to expect, the materials (with the owned + buy split), what the products bring back, and the net cost or profit per craft, per point and per step. **Add** puts a step's crafts in the Plan tab; **Add all to Plan** sends the whole route. **All recipes** shows every recipe that can still give a point at the current skill instead. See [Levelling](#levelling). |
| Ledger | | A graph of your net worth over time (liquid gold across your characters, and inventory plus auctions at market value), above your actual sales, recorded when you collect gold from the mailbox. |
| Shopping | | A shopping list for a chosen craft: reagents needed, what you already have, where to get each one, and a Buy button for auction house commodities. Recipe headers and craft steps show the current profit per item made, with per-craft and planned totals in the tooltip. |
| Profession window | | An **Add to plan** button beside Create All puts crafts of the selected recipe in the plan, for any recipe you know, profitable or not. Left-click adds one craft, right-click removes one, Ctrl changes by ten. The button shows how many are planned. |

Clicking any row that is about an item opens its price history: a grey band
from the floor to the highest listing, a blue band for the 25th to 75th
percentile, and lines for the median and the mean, with the exact numbers on
hover. Every row also
has a small refresh button that re-prices that item on the spot; on a craft (in
Crafting or Plan) it re-prices the product and all its reagents, including
intermediates you craft yourself.

A posting helper also appears beside the Blizzard sell tab when you drop an item
in. It shows market value, the current cheapest listing, sale rate, deposits for
each duration, and a suggested price with a button to apply it.

Item tooltips gain market value, cheapest listing, quantity listed, sale rate,
craft cost, vendor price and disenchant value.

## Market value

Suggestions are priced at what you could actually sell for, not at an average.
For each item the latest scan or refresh gives a **floor with depth**: walking
the listings from the cheapest upwards, the price at which a few units are
available (the "Floor depth" setting, or 5% of the units listed for small
markets). The cheapest listing sets the floor unless it is a lone stack with
nothing behind it. The **typical** price is the median floor over the last ten
scans. Market value is the current floor, capped at the typical price so a
short spike is not counted on. A floor far below typical (the "Low floor
warning" setting) is still used, since you would have to undercut it today,
but it is labelled as a low floor in tooltips and is what the Reset category
looks for. Crafting revenue, net worth and the posting helper all use this
market value.

## Commerce: Merchant's Favor

The Commerce tab works out the cheapest way to earn Merchant's Favor from the
Azeroth Commerce Authority (or Durotar Supply and Logistics). Each row is a
Waylaid Crate with its cheapest fill: every bundle the crate accepts is
priced at the cheapest of buying it, a vendor, or crafting it on one of your
characters, and divided by the Favor the crate pays.

- **Per Favor**: the cost with a crate you already hold.
- **Buy + fill**: the cost including buying the crate on the auction house.
  The footer names the cheapest overall, which is the gold value of Favor.
- The tooltip lists every fill option with its cost and source.

The crate list ships with GoldHound (from player guides) and is replaced by
what the game shows: crate item IDs from crates in your bags or on the
auction house, fill options from the crate's tooltip, and Favor per crate
from your own turn-ins. The Performance Bonus can add up to 100%, so the
lowest payout seen is the base and the average is what a crate is expected to
pay. Artisan payouts are marked ~ until you have turned one in.

### Reputation

The Reputation view (button at the top of the Commerce tab) lists every way to
gain standing you can act on now, cheapest per point first:

- **Craftsman's Writs** you hold or can buy. Cost is the writ (free if held)
  plus the requested item at its cheapest (buy, vendor or craft yourself),
  less the coin pouch the customer pays, divided by the reputation (75, 125
  or 200). A writ whose pouch is worth more than it costs shows in green.
  Each order can be delivered once a day per character; delivered ones show
  "done today" until the daily reset.
- **Sealed writs**: valued at the average cost of the orders their tier can
  open into, weighted by what your own writs have rolled.
- **Forged Delivery Receipt**: 15 Favor (at the Favor view's cheapest price)
  plus the cheapest empty crate, for 50 reputation with no daily limit. Needs
  Friendly.

The footer shows your standing and the cheapest way to the next one: today's
writs, cheapest first, then receipts for the rest.

The order list ships with GoldHound and grows as you play: a writ that opens
into an order the list lacks is filed under its tier, and quest objectives
give each order's real quantity.

### Buying from the Commerce tab

Set **Quantity** at the top of the tab, then use the row buttons (at the
auction house):

- **Buy N**: buys N crates (Favor view) or N of that writ (Reputation view),
  cheapest listings first. On the receipt row, **Crate N** buys the cheapest
  empty crates to use with receipts.
- **Fill N**: gets what N crates or N orders need, the cheapest way: bought
  on the auction house, or, when crafting it is cheaper, the crafts are added
  to the Plan tab, which lists their materials to buy.

Each purchase is confirmed in a popup and refused if the price has jumped
since the scan. Several separate listings are bought one after another;
cancelling a popup stops the rest.

### Recipes

The Recipes view ranks the Commerce Authority recipes for the professions
your characters have, quickest payback first:

- **Cost**: what it takes to own the recipe: its Favor at the Favor view's
  cheapest price, plus the cheapest route to the reputation it needs (from
  the Reputation view).
- **Profit**: what the product sells for after the cut and deposit, less the
  materials at their cheapest (bought or crafted).
- **Payback**: Cost divided by profit per craft times sales a day. This
  assumes you supply the whole market, so with other sellers it takes
  longer.
- Bind-on-pickup products cannot be sold, so those recipes show "own use".
- **Status** says what stands in the way: skill, reputation, Favor, or "buy
  now".

The footer names the recipe to aim for and the best one you can buy now.

Every Alchemy recipe ships with its reagents; Tailoring patterns ship
without, so their materials appear once GoldHound reads the pattern's tooltip
or your profession window. Reputation needs are guessed from the price until
you open the vendor (Nina Surefire or Mivin Shadowweave at Three Corners),
which records every recipe's real Favor price and reputation.

## Cooldown crafts

Crafts with a cooldown (Mooncloth, transmutes) make one per character per
cooldown, so GoldHound does not treat them as a supply:

- When pricing other crafts, restocks, plans and Commerce fills, the craft is
  used while characters have it ready (and it is cheaper than buying);
  otherwise the product is bought from the auction house. The Plan tab has
  each ready character make one and buys the rest.
- The Crafting tab suggests a cooldown craft only while one of your
  characters has it ready, and its tooltip says who and when.
- Plan steps for a cooldown craft wait until the character's cooldown is up.
- Levelling plans leave them out.

Each character's cooldowns are read when its profession window opens (and
after every craft); `/gh cooldowns` lists them. A recipe's cooldown length is
learned from the game; Mooncloth (4 days) and the transmutes are recognised by
name until then.

## Crafting stations

Some Forever recipes need a camp station placed nearby, such as the Alchemy
Laboratory, which has to be bought or crafted. GoldHound reads which recipes
need one from the profession window. One placement serves many crafts, so
each craft is charged the station's price divided by **Crafts per station**
(Settings, default 20); the tooltips show the share. The Plan tab adds one
station for each character that crafts such a recipe. Stations with nothing
to buy, like an Anvil or a Forge, cost nothing.

## Sales ledger and pending gold

A sale is recorded in the Ledger as soon as GoldHound sees it, not only when
you take the gold from the mailbox:

- **Sold**: the "A buyer has been found" message (anywhere), or a sold auction
  in your auctions list at the auction house. The gold arrives by mail about an
  hour later; the Status column shows when. Before the invoice the amount is
  an estimate (marked ~): the listing price less the auction house cut.
- **In mailbox**: the invoice has arrived. Its figures replace the estimate.
- **Collected**: you took the gold.

The Ledger footer and `/gh pending` show the gold still to collect, and net
worth counts it. A sale announced in chat is priced from your listings as last
seen at the auction house, so open your auctions there now and then.

## WoW Forever names

Forever characters have a first name and a surname, and mail goes by the full
name. GoldHound records each character by its full name when it logs in;
characters stored before this are moved over then. Until an alt has logged in
once, its full name is unknown, and plan steps that mail to it ask you to log
in on it first rather than risk mailing a stranger with the same first name.

## Will it actually sell?

Flips, resets and snipes are only worth anything if the item sells again, so
each one has to pass the same checks before it is shown:

- **Known sale rate.** Items with no observed sales are left out (the "Allow
  unknown sale rate" setting brings them back, marked as such).
- **Proven sale price.** Every scan that sees sales records the dearest unit
  price that sold. The median of those over two weeks is the price buyers
  have actually been paying. Discounts and resale are measured against that
  when it is lower than the listed market value, so an item whose "market"
  is just stock nobody buys no longer looks underpriced.
- **Days to sell.** Your units sell after everything other sellers have
  listed cheaper, so days to sell is (your units + the units ahead of you) /
  sale rate, and must be within "Max days to sell".
- **Price trend.** The trend is the Theil-Sen slope of the floor over the
  stored history (up to a week, at least 12 hours): the median slope between
  every pair of points, which a single dip barely moves but a steady decline
  does. When it is falling, the resale price is projected to when your
  average unit would sell. Resets are skipped outright when it falls faster
  than "Reset max decline %/day".

The tooltip on each row shows the proven price, trend, stock ahead of you and
the expected resale.

## Levelling

Each craft is costed at the materials (vendor, auction house or crafted
yourself, as in the Crafting tab) less what the product brings back: the market
value after the cut when the item has a known sale rate, otherwise what a
vendor pays (the "Levelling: vendor value only" setting forces the vendor
price). Enchants bring nothing back. The chance of a skill point is taken from
the recipe colour: orange 100%, yellow 75%, green 33%, grey nothing. For every
point between the current skill and the target, the recipe with the lowest net
cost per expected point is chosen, and runs of the same recipe become one step.

The game reports each recipe's colour now and the skill at which it goes grey,
but not where it turns yellow or green. GoldHound records the skill at which
each colour has been seen every time a profession window opens, and brackets
the change points from that; until then they are assumed 20 and 10 points
below grey, the spacing most recipes use. Estimated thresholds are marked with
"~" in the tooltip. Opening the profession window at new skill levels tightens
them, and colours are only known for characters that have opened the window.

### Buying recipes to level cheaper

The **Buy recipes** button on the Levelling tab lists recipes on the auction
house (from the last scan) that make the plan cheaper, or let it go further
than the recipes you know. Each one is tried in the plan from the skill it is
learned at. Each row shows what using it costs: the recipe, the materials
for the crafts it is used for, what those crafts bring back, and the
**Total**. **Saves** is how much cheaper the whole plan gets after paying for
the recipe. Recipes are picked one at a time, each counting the ones
above it, so the list works as a set. **Buy** buys the cheapest listing.

Colours come from the profession window when it has shown the recipe (or
another of your characters knows it); otherwise they are estimated from the
skill it is learned at and marked as such. Cooldown recipes are never
suggested.

## Sale rates

The game never reports how fast items sell, so GoldHound infers it:

1. Each full scan is compared with the previous one. A listing that vanished
   before its time-left band could have expired counts as a sale, except
   when it is plainly not one: a listing that only moved into a shorter
   time-left band, a bid-only auction (it cannot be bought early), or a
   listing priced above a cheaper one from the last scan that is still up
   (buyers take the cheapest first, so that one was cancelled, usually to
   undercut). The rate is units sold across the whole market per day of
   observed time, where time only counts between scans close enough together
   for a sale to be told apart from an expiry, and it tracks the last two
   weeks. Rates become available after about 12 hours of observation and
   improve with every scan; until then the sales recorded in recent scans
   give a rough rate.
2. Your own mailbox invoices give an exact rate for things you sell.

Until there is enough data a suggestion says "unknown" rather than guessing.

## Setup

1. The addon folder lives at `_classic_beta_/Interface/AddOns/GoldHound`
   (a symlink to this repository is fine).
2. Log in. Open each profession window once on every character so recipes and
   skill levels are recorded. Visit vendors you use for reagents so their prices
   are known.
3. At the auction house press **Scan AH** in the GoldHound window (`/gh`) or the
   GoldHound button on the auction house frame. The server allows roughly one
   full scan every 15 minutes.
   Between full scans, **Refresh crafts** re-prices only the items your known
   recipes make or use. It runs one auction house search per item, which the
   15-minute throttle does not apply to, so the Crafting tab can be rechecked
   every couple of minutes. A few hundred items take one to two minutes; the
   table updates as results arrive, and clicking the button again stops it.
   Reagents with an unlimited vendor price are skipped, as the vendor sets
   their price. Refreshed listings replace the full-scan listings for those
   items, so the Buy buttons use the current prices too, and each refresh adds
   a point to the item's price history. Sale rates still only come from full
   scans.
   Right-click **Scan AH** (or `/gh auto`) to turn on auto-scan: while the
   auction house stays open, a new full scan starts each time the cooldown
   ends, so you can park a character at the auctioneer and let the price
   history build up.
   The listings from the last scan, with any refreshes since, are saved, so
   the opportunities are still there after a reload or relog. The Age column
   shows how old the prices behind each row are, and the small refresh button
   on a row re-checks just that item (or that craft and its reagents).
   Click a row for the item's price chart. Alt-click any item link, in chat,
   your bags or any other window, to open the same chart.
4. Scan at least three times over a day or two. Flips and resets need price
   history before they appear.

## Commands

| Command | Effect |
| --- | --- |
| `/gh` | Toggle the window |
| `/gh scan` | Full scan (add `force` to ignore the local cooldown) |
| `/gh auto [on\|off]` | Auto-scan: start a full scan whenever the cooldown ends while the auction house is open |
| `/gh refresh` | Re-price only the items your recipes make and use (add `force` to ignore the cooldown, `stop` to cancel) |
| `/gh minprofit 1g50s` | Minimum profit before something is suggested (0 disables) |
| `/gh minroi 25` | Minimum return on investment in percent; a suggestion must clear both thresholds, so set the flat minimum to 0 to go by ROI alone (0 disables) |
| `/gh discount 30` | How far below market a flip or snipe must be, in percent |
| `/gh resetdiscount 35` | How far below the price history a reset buy must be |
| `/gh cut 5` | Auction house cut applied to every sale estimate |
| `/gh tooltip` | Toggle the tooltip lines |
| `/gh status` | Database summary |
| `/gh units auto\|unit\|stack` | How the full scan reports commodity buyouts. Auto-detected after each scan by comparing one listing with a live search; override only if the detection is wrong |
| `/gh reset prices\|sales\|recipes\|vendors\|ledger\|worth` | Wipe stored data (`sales` clears only sale rates, keeping price history) |
| `/gh perf [report\|reset]` | Profiler: while on, any GoldHound call over 50 ms and any frame over 1 s is reported in chat with what took the time; `report` lists the slowest functions |
| `/gh cooldowns` | Cooldown crafts (Mooncloth, transmutes) and when each character can make them next |
| `/gh pending` | Sale gold not collected yet: in mailboxes and on its way, per character |

## Notes on the Forever client

- Interface version 16001, modern `C_AuctionHouse`, `C_TradeSkillUI` and `C_Item` APIs.
- Early beta builds wrote SavedVariables but did not reload them. If the price
  database is empty after a relog on an old build, that is the cause.
- Classic-era disenchant tables and deposit rates are used as estimates and may
  need adjusting once Forever's numbers are confirmed.
