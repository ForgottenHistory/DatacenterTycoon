# Gnome models

Modeled in Blender, exported as GLB, uploaded as Model assets to the game owner's account,
then rigged by `tools/BuildGnomeRigs.luau` into `ServerStorage.GnomeRigs` (saved in the place file).

| Kind    | File              | Asset id        |
|---------|-------------------|-----------------|
| Thief   | GnomeThief.glb    | 73746481247997  |
| Soldier | GnomeSoldier.glb  | 121466849370848 |
| Brute   | GnomeBrute.glb    | 78524775215897  |
| Tank    | GnomeTank.glb     | 113573051641627 |

To redo a rig: insert the asset into Workspace as `Gnome<Kind>`, then run the builder script in Studio.
Mesh pieces are named `<Kind>_<Group>_<Piece>`; colours are set by the builder (the importer drops them).
