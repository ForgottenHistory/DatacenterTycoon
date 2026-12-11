# Datacenter Tycoon

A Roblox tycoon: build an endless datacenter of GPU racks in a white backrooms
void, while gnomes raid it to steal your graphics cards. More compute brings
bigger raids, from thieves up to gnome armies and tanks. Fight back with your
gun, armor and floor-standing turrets.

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
game.ServerStorage.TycoonDebug:Invoke("FillRacks", 6)
game.ServerStorage.TycoonDebug:Invoke("Raid")
```
