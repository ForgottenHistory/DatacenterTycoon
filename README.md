# Datacenter Tycoon

A Roblox tycoon: build an endless datacenter of GPU racks in a white backrooms
void, while gnomes raid it to steal your graphics cards. More compute brings
bigger raids, from thieves up to gnome armies, tanks, zeppelins, a flying
carrier and dragons. Fight back with your gun, armor and floor-standing turrets.

## Building a server

Nothing is instant. Each rack is put together by hand:

1. **Order** parts at the desk computer (Parts Shop). They arrive as crates on the delivery pallet.
2. **Carry** them (one at a time until you upgrade your pack) and set a Rack Kit on a floor pad.
3. **Hold** to assemble the kit, slot a PSU, switch and GPUs into their bays, and hold to push each one home.
4. **Cable** it: drag a power cable from the breaker cabinet and a network cable from the core
   (priced by length), then patch every GPU to a switch port.

A rack only earns when its PSU can cover its GPUs' watts. Gnomes yank GPUs off their rails and
tanks blow uplinks out, so raids leave repair work behind. The rules live in `src/shared/Config.luau`
(`Parts`, `Bays`, `Ports`, `Build`) and the server logic in `src/server/BuildService.luau`.

**Guns** are sold in the Parts Shop's Weapons tab and arrive as crates: picking the crate up unpacks
it and the gun is yours for good. Own as many as you like and press F to switch. Besides the main
line (Pistol up to Reality Eraser) there are scatterguns that hit everything in a short cone,
launchers with a blast, and long-range rifles (`Config.Weapons`; `Cone`, `Splash`, `Range`). On a
shared layer everyone can use any gun the layer owns.

**Robots** are the Parts Shop's Robots tab: one of each, bought once, unpacked from their crate at
the pallet. They wait on docks beside the pallet and roll along the aisles to their work, slower
than doing it by hand (`Config.Robots`, `Config.RobotRules`, `server/RobotService.luau`):

- **Fixer Bot** (Matrix 2) repairs damaged turrets, bringing dead ones back online first.
- **Swapper Bot** (Matrix 4) takes GPU and PSU crates off the pallet and swaps them in for the
  weakest part they beat, selling the old part for half its price. A GPU only goes where the
  rack's PSU can feed it, and a new PSU goes to the most loaded rack.
- **Builder Bot** (Matrix 6) takes Rack Kits off the pallet, sets them on the next free spot and
  assembles them. With no kits to build it fits PSU, switch and GPU crates into empty bays, and
  patches each GPU to the rack's switch. Running the power and network cables is still yours.

**Skills** belong to the player, not the layer, and go with them onto a friend's layer. Every gnome
killed on a layer counts for everyone standing on it; each level is one point, up to level 16. There
are four trees of eight skills (six passives, two abilities), learned top to bottom, so the cap pays
for two whole trees and a crew of four can cover all of them: **Gunslinger** (your gun), **Engineer**
(turrets), **Operator** (racks, money, robots) and **Warden** (survival and the crew). Skills marked
Crew help the whole layer and don't stack between players. K opens the trees, abilities are on R, T,
Y and H, and resetting is free outside a raid. Everything is in `Config.Skills` and
`Config.SkillRules`; the screen is `client/Skills.client.luau`.

The desk computer also runs **Upgrades** (armor, carrying capacity, pallet size, turret permit,
network core) and the
**Turret Depot**: turrets ship as crates too, and are set down by carrying one out and clicking the floor.
A turret does nothing until it has power: click its junction box to pull a cable, then click the
breaker cabinet. Each turret draws watts (`Config.TurretTypes[].Watts`) from the same grid as the racks,
so a short grid slows both the GPUs and the turrets' fire rate. Later turrets reuse an earlier one's
mechanics through a `Base` field.

Some turrets don't shoot. **Decoys** (Decoy Rack, Hardlight Bulwark, Aegis Monolith) have a lot of
health and draw gnome gunfire away from you and the other turrets while powered (`Taunt`). **Cryo**
turrets (Cryo Emitter, Absolute Zero) pulse cold that slows every gnome in their ring (`Slow`).
You can **take a turret's controls**: walk up to a working one and press E (or click it with empty
hands). It points where you point and fires while you hold click, with +25% damage, +40% fire rate and
+15% range, and its label reads MANNED. E again, or walking away, lets go and it goes back to aiming
by itself (`Config.Defense.Man*`, `src/client/TurretControl.client.luau`).

**Swapping parts.** With a part in hand, hold click on a seated part of the same kind to swap them
in one go: the new part takes over the old one's cables and the old one comes out into your hands.

Every working GPU puts traffic on the **network core**. Past the core's capacity GPU income is
throttled, so the core has to be upgraded as compute grows (`Config.CoreTiers`).

A **trash can** stands beside the pallet: carry a part you don't want to it and click to bin it for
half its price (`Config.Trash`). The raid panel's **SKIP** button calls the next raid in early and
pays half the income the skipped wait would have earned (`Config.SkipRaid`).

**Overrun.** Dying three times in one raid (two more for each extra player on the layer) loses it:
every gnome leaves at once with whatever it is carrying, and they take 10% of your cash on the way
out (`Config.Rout`). Very rarely a skeleton sprints across the warehouse (`Config.Skeleton`); it does
nothing. Rarer still, dark figures stand far out in the fog and watch; they are gone once you get
close (`Config.Shadows`).

**Power** works the same hands-on way. The breaker cabinet supplies 300 W for free; past that, GPUs
slow down until you add hamster power (Hamster Mart on the computer):

1. Order a **Hamster Wheel Kit** and a **hamster**, carry the kit to an orange pad beside the breaker.
2. Hold click to assemble the wheel, then click it with the hamster in hand.
3. Click the breaker, then the wheel's generator socket, to run the cable.

Ten hamster tiers (Dwarf 250 W up to Hamster Prime 3 MW) can be swapped into any of up to 20 wheels;
the old hamster comes back out into your hands. Each tier powers about a dozen GPUs of its own tier, so
power stays a real limit late in the game. Numbers are in `Config.Hamsters` and `Config.Power`.

**Progression** runs through the Matrix, the entity that owns the warehouse. Its black obelisk stands
by the network core: hold click on it to feed it money, or pay in from MATRIX.EXE on the computer.
Each of its nine levels unlocks the next tier of GPU, PSU, hamster, network core, turret, gun and armor,
from the Pro GPU up to the Reality Kernel. The computer shows what the next level holds; everything
beyond that is listed as `???`. Levels and prices are in `Config.MatrixLevels`; an item's `Level`
field says which level it needs.

## Setup

- Tools are managed by [Rokit](https://github.com/rojo-rbx/rokit): run `rokit install`.
- Run `rojo serve` and connect the Rojo plugin in Studio.
- Code lives in `src/` (`shared` → ReplicatedStorage, `server` → ServerScriptService,
  `client` → StarterPlayerScripts).

**Special waves.** The weather is rolled for the whole server every 120 seconds, with a 55% chance
of a special wave, and never more than two clear rolls in a row (`Config.WaveRules`). While one is up, every layer's raids are that wave (a layer's first two raids are
always ordinary): the void changes colour, something falls from the sky, a title card names it, and a tag under the threat
panel lists its modifiers. Rules are in `Config.Waves`, looks in `src/client/WaveFx.client.luau`.

| Wave | What changes |
|---|---|
| Blood Moon | +60% health, +25% speed, x2 bounty. Red void, rising embers. |
| Blackout | Turrets fire 40% slower with 30% less range, x1.5 bounty. Dark, you carry a light. |
| Gold Rush | Fast golden gnomes worth x5 that give up and leave early. |
| The Swarm | Three times as many gnomes at half size and 40% health. |
| Titan March | A third as many, nearly twice the size, x5 health, x4 bounty. The camera thumps. |
| Undermined | Every gnome burrows up inside the base. Dust haze. |
| Matrix Glitch | Gnomes skip forward every few seconds; the picture flickers. x2 bounty. |
| Air Raid | The whole raid flies (20% bigger, x1.5 bounty). Sirens, dusk and falling ash. Only once a flyer has found you. |

**Layers and co-op.** Every player's datacenter is its own layer, and each has an elevator booth
off to the side of the deliveries. Its panel lists every layer on the server. Riding home is
immediate; asking to join someone else's layer sends its host a prompt, and the doors only close if
they accept within 30 seconds. Partners share the host's cash, upgrades, gun, armour, raids and
build work for as long as they stay (up to 4 on a layer), and the host can send them home from the
panel. Progress on a layer belongs to its host; a partner's own layer sleeps (no income, raid clock
paused) until they ride back. The elevator music plays inside the cabin and during the ride only.
Raids are sized for the crew on the layer when they launch: each player past the first adds +50% raid
budget, +20% gnome health and +20% bounty (`Config.Coop`), and the threat panel shows a CREW badge.

**Saving.** Progress saves every minute and on leaving. The desk computer's **System** program has
Save now and Reset progress (asks twice, wipes the layer back to a starter rack).

**Mr. Nil** is a tall man in a suit who sometimes turns up beside the delivery pallet while no raid
is on (a 30% roll every 50 seconds). He sells up to three kinds of crate from the *next* Matrix level
at 35-60% off, one to three of each, and leaves after 90 seconds, when a raid is announced, or when
he sells out. Numbers are in `Config.Broker`; the logic is `src/server/BrokerService.luau`.

## Gnome kinds

The rank and file in `Config.GnomeKinds`, unlocked by compute: thieves, soldiers, brutes and tanks, then a
military line (Raider, Commando, Exo-Gnome, Siege Tank), then demons (Imp, Hellfire Cultist, Pit Fiend,
Hell Engine, Gnome Archdemon). Each later kind names one of the first four as its `Base` for its rig,
animation and behaviour; `GnomeService` repaints the rig and adds horns, wings and fire (`LOOKS`).
A raid draws only from the newest `Config.RaidKinds` kinds.

Some kinds do more than walk in and steal:

- **Burrowers** (`Burrow`): Mole Gnomes and Grave Graspers crack the floor for a moment, then erupt
  next to the racks or next to you. A powered Seismic Thumper seals the floor inside its ring.
- **Grabbers** (`Grab`): Clingers and Graspers climb on your back, slow you and chew. Jump three times
  to throw one off.
- **Skater Gnome**: a thief on a skateboard, about twice as fast as anything else early on.
- **War machines**: Power Suit Gnome, Gnome Howitzer (shells you from the fog, range 230),
  Gnome Mech, Land Cruiser.
- **Bosses** (`Boss`): every fourth raid is led by the strongest boss your compute has earned:
  Grimbold the Rack-Reaper, Generalissimo Krumpus Ironbeard, Dr. Vexnik Skullwrench, Malgrim Devourer
  of Uptime, Zargothrax the Unpatched. A boss has a health bar at the top of the screen and keeps
  summoning reinforcements up through the floor (`Config.Boss`).

**The air wing.** Once your compute attracts the first flyer (300), 30% of every raid's budget is
spent on aircraft instead of the column on the ground, drawn from the newest three flying kinds
(`Config.Air`; a kind flies if it has `Flies`, its cruising height). The ceiling is still there, so
they come in low:

- **Gnome Gyrocopter**, **Gnome Gunship**: hover and shoot like soldiers.
- **Balloon Thief**, **Soul Lantern**: drift over a rack, fish a GPU out on a hook and float off with it.
- **Gnome Biplane**, **Gnome Jet**, **Cinder Drake**: can't stop, so they make strafing runs. Drakes
  breathe a cone of fire instead of bullets (`Breath`).
- **Gnome Bomber**, **Magma Wyrm**: fly over a turret, a cabled rack or you and drop on it.
- **War Zeppelin**, **Sky Dreadnought**, **Abyssal Ark**: slow airships that shell like tanks and
  parachute troops in once they are over the racks (`Drops`, `DropCount`).
- **Air bosses**: The Crimson Baron (a triplane that calls gyrocopters), the flying carrier
  *Unscheduled Downtime* (launches jets, drops mechs) and Ignarax, the last server dragon. They share
  the every-fourth-raid slot with the ground bosses: whichever your compute unlocked last leads.

Flame turrets and thumpers can't touch anything that flies; everything else can. Whatever is shot
down falls burning and its wreck does a quarter of its health to the gnomes it lands on. Flyers are
built from parts in `GnomeService` (`buildCopter`, `buildAirship`, ...), held up by a LinearVelocity
and an AlignOrientation instead of a Humanoid, and `client/GnomeAnimator` turns their propellers and
beats their wings (`Spin` and `Flap` joints).

Turrets built for the air (`AntiAir`): **Flak Tower** (Matrix 2), **Skyhammer Battery** (5) and
**Starfall Lance** (8) shoot flyers first and hit them three times as hard.

On the ground, anything with a body radius of 3 studs or more (every tank, mechs, bosses, most of a
Titan March) collides with the floor only and walks straight through racks and furniture, so the
big ones can no longer wedge themselves between the servers (`Config.Air.Clip`).

**Prestige.** Once the Matrix has let you all the way in, the last row of MATRIX.EXE lets you pay it
to reboot reality ($1T the first time, $1T more each time after, `Config.Prestige`). Your layer
starts over from one rack; your skills and skill XP stay, and every prestige level adds 50% GPU
income for good, so each climb back is quicker. You come back wearing something everyone on the
server can see, and each level keeps what came before:

| Prestige | Title | You wear |
| --- | --- | --- |
| 1 | Rebooted | A title and a star over your head (one more star per level) |
| 2 | Overclocked | A ribbon of light behind your feet |
| 3 | Gold Master | Every gun you hold is solid gold |
| 4 | Uptime Saint | A turning halo |
| 5 | Cluster Lord | The three best GPUs in orbit round you |
| 6 | Gnomekeeper | A gnome in a jar on your back |
| 7 | Daemon | Matrix code rising from the floor under you |
| 8 | Rack Royalty | A jewelled crown |
| 9 | Wyrmblood | Beating dragon wings |
| 10 | The Matrix Itself | Your whole body glows through |

The gear is built from parts in `server/PrestigeService` and welded to the character;
`client/Prestige` turns the halo and the orbit and beats the wings.

Turrets built for these: Seismic Thumper and Tectonic Hammer (area slam, no burrowing in range),
Long Tom Counter-Battery (out-ranges howitzers), Orbital Uplink and Judgement Array (strike the
biggest thing anywhere on the floor).

## Gnome models

The gnome rigs live in the place file (`ServerStorage.GnomeRigs`), not in this repo.
See `assets/README.md` for the source models, asset ids and how to rebuild them
with `tools/BuildGnomeRigs.luau`.

## Studio debugging

During a playtest in Studio, from the command bar:

```lua
game.ServerStorage.TycoonDebug:Invoke("Cash", 100000)
game.ServerStorage.TycoonDebug:Invoke("FillRacks", 6) -- racks 2..6 built, wired, full of GPUs
game.ServerStorage.TycoonDebug:Invoke("Kit", 2)       -- an empty, unwired rack in slot 2
game.ServerStorage.TycoonDebug:Invoke("Raid")
game.ServerStorage.TycoonDebug:Invoke("Broker")       -- Mr. Nil turns up now
game.ServerStorage.TycoonDebug:Invoke("Wave", "Glitch") -- next raid is that special wave
game.ServerStorage.TycoonDebug:Invoke("Weather", "BloodMoon") -- server-wide special wave (no id: clear)
game.ServerStorage.TycoonDebug:Invoke("Layer", 1)     -- a stand-in neighbour's layer to ride to
game.ServerStorage.TycoonDebug:Invoke("Clear")        -- every gnome on your layer drops dead
game.ServerStorage.TycoonDebug:Invoke("Turrets")      -- one of every turret, not yet cabled
game.ServerStorage.TycoonDebug:Invoke("Spawn", "Imp") -- one gnome of that kind (every kind if omitted)
game.ServerStorage.TycoonDebug:Invoke("Spawn", "Krumpus") -- a boss: Grimbold, Krumpus, Skullwrench, Malgrim, Zargothrax
game.ServerStorage.TycoonDebug:Invoke("Spawn", "Carrier") -- an air boss: Baron, Carrier, Ignarax
game.ServerStorage.TycoonDebug:Invoke("Prestige", 10)     -- wear a prestige level (0-10) without rebooting
game.ServerStorage.TycoonDebug:Invoke("Wave", "AirRaid")  -- needs 300 compute: FillRacks first
```
