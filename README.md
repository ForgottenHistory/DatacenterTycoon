# Datacenter Tycoon

A Roblox tycoon: build an endless datacenter of GPU racks in a white backrooms
void, while gnomes raid it to steal your graphics cards. More compute brings
bigger raids, from thieves up to gnome armies and tanks. Fight back with your
gun, armor and floor-standing turrets.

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

The desk computer also runs **Upgrades** (gun, armor, carrying capacity, network core) and the
**Turret Depot**: turrets ship as crates too, and are set down by carrying one out and clicking the floor.

Every working GPU puts traffic on the **network core**. Past the core's capacity GPU income is
throttled, so the core has to be upgraded as compute grows (`Config.CoreTiers`).

## Setup

- Tools are managed by [Rokit](https://github.com/rojo-rbx/rokit): run `rokit install`.
- Run `rojo serve` and connect the Rojo plugin in Studio.
- Code lives in `src/` (`shared` → ReplicatedStorage, `server` → ServerScriptService,
  `client` → StarterPlayerScripts).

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
```
