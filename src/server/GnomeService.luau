--!strict
-- Gnome raids. Each player gets a raid director that sends waves of gnomes out
-- of the fog. Thieves and brutes walk up to racks and carry GPUs off into the
-- fog; soldiers shoot the player; tanks shell the player and knock racks
-- offline. The more compute you run, the bigger the raids get. Later raids
-- bring an air wing: gyrocopters, balloons, planes, airships and dragons.

local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Format)

local R = Config.Raid
local W = Config.Warehouse
local GROUND_Y = 1

pcall(function()
	PhysicsService:RegisterCollisionGroup("Gnomes")
end)
PhysicsService:CollisionGroupSetCollidable("Gnomes", "Gnomes", false)
-- A gnome hanging off your back mustn't shove you around
pcall(function()
	PhysicsService:RegisterCollisionGroup("GnomeLatched")
end)
for _, group in { "Default", "Gnomes", "GnomeLatched" } do
	PhysicsService:CollisionGroupSetCollidable("GnomeLatched", group, false)
end
-- The really big ones would wedge themselves between the racks, so they
-- collide with the floor (PlotService's "Floor" group) and nothing else
for _, group in { "GnomesBig", "Floor", "Turrets" } do
	pcall(function()
		PhysicsService:RegisterCollisionGroup(group)
	end)
end
for _, group in { "Default", "Gnomes", "GnomeLatched", "GnomesBig", "Turrets" } do
	PhysicsService:CollisionGroupSetCollidable("GnomesBig", group, false)
end

export type Hooks = {
	Set: (name: string, value: any) -> (), -- a HUD value for everyone on this layer
	Targets: () -> { Player }, -- everyone standing on this layer
	Origin: CFrame,
	Parent: Instance,
	GetRacks: () -> { [string]: Config.Rack },
	RacksChanged: (slot: string) -> (),
	StorePart: (partId: string) -> boolean, -- put a recovered part on the delivery pallet
	AddCash: (amount: number) -> (),
	Killed: (boss: boolean) -> (), -- a gnome died (not escaped): skill experience for the crew
	Notify: (message: string, kind: string, only: Player?) -> (), -- everyone on the layer, or just one of them
	Fx: (kind: string, ...any) -> (),
	-- Defenses the gnomes shoot back at: anything with Position and Disabled
	GetTurrets: () -> { [any]: any },
	DamageTurret: (turret: any, amount: number) -> (),
	RaidEnded: () -> (),
}

type Carried = { Gpu: string, Slot: string, Bay: string }

-- How a flyer is held up and where it is headed
type Fly = {
	Plane: boolean, -- always moving, turns in arcs (planes and dragons); the rest hover
	Alt: number, -- studs above the floor
	Goal: Vector3,
	Offset: Vector3, -- hoverers: its own station off to one side, so a flight doesn't stack up on one spot
	Face: Vector3?, -- hoverers: what to point at while holding station
	Heading: Vector3,
	Vel: Vector3,
	Bank: number,
	Turn: number,
	Accel: number,
	Tilt: number,
	Bob: number,
	Seed: number,
	Mover: LinearVelocity,
	Gyro: AlignOrientation,
	Phase: string, -- planes: "In" on a run, "Out" coming back round
	PhaseUntil: number,
	Turret: any?, -- what this run is aimed at, if not a player
	Slot: string?,
	Picked: boolean,
	Breath: ParticleEmitter?,
}

export type Gnome = {
	Kind: Config.GnomeKind,
	Model: Model,
	Root: BasePart,
	Humanoid: Humanoid, -- not on flyers: check Fly first
	Fly: Fly?,
	Clip: boolean, -- too big for the aisles: walks straight through the furniture
	Dropped: number, -- airships: paratroopers already out
	NextDrop: number,
	Health: number,
	MaxHealth: number,
	Bounty: number,
	Alive: boolean,
	Fleeing: boolean,
	FleeGoal: Vector3?,
	Born: number,
	Carrying: { Carried },
	CarryParts: { BasePart },
	Bar: Frame,
	Label: TextLabel,
	TargetSlot: string?,
	StealTimer: number,
	NextShot: number,
	Path: { Vector3 }?,
	PathIndex: number,
	PathGoal: Vector3?,
	PathTime: number,
	Computing: boolean,
	Agent: { [string]: any },
	Latch: { Conns: { RBXScriptConnection }, Jumps: number, Humanoid: Humanoid, Root: BasePart }?, -- riding a player's back
	StunUntil: number,
	Summoned: boolean, -- called up by a boss
	NextSummon: number,
	NextBlink: number,
	ChillUntil: number, -- slowed by a cryo turret until then
	ChillFactor: number,
}

export type Raid = {
	Hooks: Hooks,
	Gnomes: { [Model]: Gnome },
	Count: number,
	State: string, -- "Calm" | "Incoming" | "Active"
	NextAt: number?,
	HadRaid: boolean,
	Spawning: number,
	Running: boolean,
	Folder: Folder,
	Rng: Random,
	RaidNumber: number,
	Wave: Config.Wave?, -- the special wave this raid is, if any
	ForceWave: string?, -- studio testing: the next raid is this wave
	Boss: Gnome?,
	Deaths: number, -- player deaths this raid
	Routed: boolean, -- the players lost this raid: everything is leaving
	BountyScale: number, -- skills: cash multiplier on dead gnomes
	ExtraDeaths: number, -- skills: more deaths allowed before a rout
	LockedUntil: number, -- skills: no GPU can be pulled before this os.clock()
	Slowed: { [Humanoid]: number }, -- walk speeds of grabbed players, from before they were grabbed
	Easy: boolean, -- the layer plays Config.Difficulty.Easy
}

local GnomeService = {}

-- ── Helpers ──────────────────────────────────────────────────────────────

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function flatDist(a: Vector3, b: Vector3): number
	return (flat(a) - flat(b)).Magnitude
end

local function rackPosition(raid: Raid, slot: string): Vector3
	local x, z = Config.SlotPosition(tonumber(slot) :: number)
	return (raid.Hooks.Origin * CFrame.new(x, GROUND_Y, z)).Position
end

-- Middle of the rack grid, which is where raids converge
local function center(raid: Raid): Vector3
	local furthest = 1
	for slot in raid.Hooks.GetRacks() do
		furthest = math.max(furthest, tonumber(slot) or 1)
	end
	local rows = math.ceil(furthest / W.Columns)
	local z = W.FirstRowZ - (rows - 1) * W.SpacingZ / 2
	return (raid.Hooks.Origin * CFrame.new(0, GROUND_Y, z)).Position
end

-- Everyone the gnomes can go for: alive, and close enough to the racks
local function targetRoots(raid: Raid): { BasePart }
	local roots = {}
	local c = center(raid)
	for _, player in raid.Hooks.Targets() do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if humanoid and humanoid.Health > 0 and root and flatDist(root.Position, c) <= R.EscapeRadius then
			table.insert(roots, root)
		end
	end
	return roots
end

-- The player a gnome standing at `from` would go for (co-op: the nearest one)
local function ownerRoot(raid: Raid, from: Vector3?): BasePart?
	local at = from or center(raid)
	local best: BasePart? = nil
	local bestDist = math.huge
	for _, root in targetRoots(raid) do
		local d = flatDist(root.Position, at)
		if d < bestDist then
			best, bestDist = root, d
		end
	end
	return best
end

local function difficulty(raid: Raid): Config.Difficulty
	return Config.GetDifficulty(raid.Easy)
end

-- On Easy no single gnome hit takes more than a share of a player's max
-- health, so a shell can hurt badly but never one-shots anyone
local function hurtPlayer(raid: Raid, humanoid: Humanoid, amount: number)
	local d = difficulty(raid)
	humanoid:TakeDamage(math.min(amount * d.EnemyDamage, humanoid.MaxHealth * d.MaxHitShare))
end

local function damageOwner(raid: Raid, at: Vector3, radius: number, amount: number)
	for _, root in targetRoots(raid) do
		local dist = (root.Position - at).Magnitude
		local humanoid = (root.Parent :: Instance):FindFirstChildOfClass("Humanoid")
		if dist <= radius and humanoid then
			local falloff = if radius > 0 then 1 - 0.5 * (dist / radius) else 1
			hurtPlayer(raid, humanoid, amount * falloff)
		end
	end
end

-- ── Building gnome models ────────────────────────────────────────────────

local COLORS = {
	Skin = Color3.fromRGB(255, 205, 170),
	Nose = Color3.fromRGB(240, 150, 140),
	Beard = Color3.fromRGB(245, 245, 245),
	Boot = Color3.fromRGB(70, 45, 30),
	Eye = Color3.fromRGB(15, 15, 15),
	Tread = Color3.fromRGB(30, 30, 30),
}

local KIND_STYLE: { [string]: { Coat: Color3, Hat: Color3 } } = {
	Thief = { Coat = Color3.fromRGB(60, 90, 200), Hat = Color3.fromRGB(220, 40, 40) },
	Soldier = { Coat = Color3.fromRGB(85, 105, 55), Hat = Color3.fromRGB(60, 75, 40) },
	Brute = { Coat = Color3.fromRGB(120, 40, 120), Hat = Color3.fromRGB(150, 20, 20) },
	Tank = { Coat = Color3.fromRGB(95, 110, 70), Hat = Color3.fromRGB(220, 40, 40) },
}

local function part(model: Model, root: BasePart, size: Vector3, offset: CFrame, color: Color3, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Size = size
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	if shape then
		p.Shape = shape
	end
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = false
	p.CanTouch = false
	p.Massless = true
	p.CastShadow = false
	p.CollisionGroup = "Gnomes"
	p.CFrame = root.CFrame * offset
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = root
	weld.Part1 = p
	weld.Parent = p
	p.Parent = model
	return p
end

local function ellipsoid(model: Model, root: BasePart, size: Vector3, offset: CFrame, color: Color3): Part
	local p = part(model, root, size, offset, color)
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = p
	return p
end

-- Pointy hat: a stack of shrinking discs, slightly tilted
local function hat(model: Model, root: BasePart, base: CFrame, s: number, color: Color3)
	local tilt = base * CFrame.Angles(math.rad(-8), 0, math.rad(6))
	local widths = { 1.5, 1.15, 0.85, 0.55, 0.3 }
	for i, w in widths do
		local y = (i - 1) * 0.42 * s
		part(model, root, Vector3.new(0.45 * s, w * s, w * s), tilt * CFrame.new(0, y, 0) * CFrame.Angles(0, 0, math.rad(90)), color, Enum.PartType.Cylinder)
	end
end

local function gnomeHead(model: Model, root: BasePart, at: CFrame, s: number, hatColor: Color3, soldier: boolean)
	ellipsoid(model, root, Vector3.new(1.25, 1.2, 1.2) * s, at, COLORS.Skin)
	ellipsoid(model, root, Vector3.new(0.42, 0.42, 0.42) * s, at * CFrame.new(0, -0.1 * s, -0.6 * s), COLORS.Nose)
	for _, x in { -0.25, 0.25 } do
		ellipsoid(model, root, Vector3.new(0.15, 0.2, 0.1) * s, at * CFrame.new(x * s, 0.15 * s, -0.55 * s), COLORS.Eye)
	end
	ellipsoid(model, root, Vector3.new(1.15, 1.1, 0.7) * s, at * CFrame.new(0, -0.5 * s, -0.35 * s), COLORS.Beard)
	if soldier then
		-- Helmet instead of a pointy hat
		ellipsoid(model, root, Vector3.new(1.45, 0.85, 1.45) * s, at * CFrame.new(0, 0.45 * s, 0), hatColor)
	else
		hat(model, root, at * CFrame.new(0, 0.55 * s, 0), s, hatColor)
	end
end

local function makeRoot(model: Model, size: Vector3, cf: CFrame): Part
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = size
	root.Transparency = 1
	root.CFrame = cf
	root.CanCollide = true
	root.CanTouch = false
	root.CollisionGroup = "Gnomes"
	root.Parent = model
	model.PrimaryPart = root
	return root
end

-- Fallback look, built from plain parts, used if the place has no
-- ServerStorage.GnomeRigs (see tools/BuildGnomeRigs.luau)
local function buildLegacy(kind: Config.GnomeKind, at: Vector3, facing: Vector3): (Model, BasePart, number)
	local model = Instance.new("Model")
	model.Name = kind.Name
	local baseId = Config.GnomeBase(kind)
	local style = KIND_STYLE[baseId] or KIND_STYLE.Thief
	local s = kind.Scale
	local hipHeight: number
	local root: Part

	if baseId == "Tank" then
		hipHeight = 0.6
		local rootSize = Vector3.new(8, 3, 11)
		local pos = Vector3.new(at.X, GROUND_Y + hipHeight + rootSize.Y / 2, at.Z)
		root = makeRoot(model, rootSize, CFrame.lookAt(pos, pos + flat(facing)))
		part(model, root, Vector3.new(7.6, 2.4, 10.4), CFrame.new(0, 0.2, 0), style.Coat)
		for _, x in { -4.4, 4.4 } do
			part(model, root, Vector3.new(1.8, 2.8, 11.6), CFrame.new(x, -0.7, 0), COLORS.Tread)
			for i = -2, 2 do
				part(model, root, Vector3.new(1.4, 1.4, 1.9), CFrame.new(x * 1.08, -0.9, i * 2.2) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(70, 70, 70), Enum.PartType.Cylinder)
			end
		end
		part(model, root, Vector3.new(5, 1.8, 5), CFrame.new(0, 2.3, 1), style.Coat:Lerp(Color3.new(0, 0, 0), 0.15))
		part(model, root, Vector3.new(7.5, 0.8, 0.8), CFrame.new(0, 2.4, -4.8) * CFrame.Angles(0, math.rad(90), 0), COLORS.Tread, Enum.PartType.Cylinder)
		-- The commander pokes out of the hatch
		gnomeHead(model, root, CFrame.new(0, 3.9, 2), 1.2, style.Hat, false)
		local muzzle = Instance.new("Attachment")
		muzzle.Name = "Muzzle"
		muzzle.Position = Vector3.new(0, 2.4, -8.6)
		muzzle.Parent = root
	else
		hipHeight = 1.2 * s
		local rootSize = Vector3.new(1.6, 2, 1.4) * s
		local pos = Vector3.new(at.X, GROUND_Y + hipHeight + rootSize.Y / 2, at.Z)
		root = makeRoot(model, rootSize, CFrame.lookAt(pos, pos + flat(facing)))
		for _, x in { -0.4, 0.4 } do
			part(model, root, Vector3.new(0.5, 0.7, 0.5) * s, CFrame.new(x * s, -1.4 * s, 0), Color3.fromRGB(60, 50, 40))
			part(model, root, Vector3.new(0.6, 0.45, 0.85) * s, CFrame.new(x * s, -1.95 * s, -0.12 * s), COLORS.Boot)
		end
		ellipsoid(model, root, Vector3.new(1.9, 1.9, 1.7) * s, CFrame.new(0, -0.15 * s, 0), style.Coat)
		part(model, root, Vector3.new(1.75, 0.22, 1.55) * s, CFrame.new(0, -0.35 * s, 0), Color3.fromRGB(35, 25, 20))
		gnomeHead(model, root, CFrame.new(0, 1.2 * s, 0), s, style.Hat, baseId == "Soldier")
		if baseId == "Soldier" then
			part(model, root, Vector3.new(0.25, 0.3, 1.2) * s, CFrame.new(0.75 * s, -0.05 * s, -0.7 * s), Color3.fromRGB(25, 25, 25))
		end
		local muzzle = Instance.new("Attachment")
		muzzle.Name = "Muzzle"
		muzzle.Position = Vector3.new(0.75, 0, -1.35) * s
		muzzle.Parent = root
	end
	return model, root, hipHeight
end

-- ── Looks for the later kinds ────────────────────────────────────────────
-- They reuse the four rigs, repainted by part name (Head_Skin, Torso_Coat...)
-- and given horns, wings and fire where it applies.

type Look = {
	Colors: { [string]: Color3 },
	Neon: { string }?,
	Metal: { string }?,
	Extras: { string }?, -- bolted-on kit: "Board", "Cannons", "Dome", "Pack", "LongBarrel", "Sponsons", "Crown"
	Horns: number?, -- size multiplier
	HornCount: number?,
	HornColor: Color3?,
	Wings: number?,
	Fire: number?,
	Light: Color3?,
}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local BONE = rgb(235, 225, 200)
local EMBER = rgb(255, 110, 30)
local GOLD = rgb(255, 200, 40)
local LOOKS: { [string]: Look } = {
	Mole = {
		Colors = {
			Coat = rgb(92, 68, 46), Sleeve = rgb(92, 68, 46), Hat = rgb(250, 190, 30), Mask = rgb(40, 30, 22), Sack = rgb(60, 46, 34),
			Pants = rgb(66, 50, 36), Boot = rgb(30, 24, 18), Belt = rgb(30, 24, 18), Beard = rgb(120, 96, 70), Eyes = rgb(255, 240, 150),
		},
		Neon = { "Eyes" },
	},
	Clinger = {
		Colors = {
			Coat = rgb(120, 200, 60), Sleeve = rgb(120, 200, 60), Hat = rgb(200, 40, 160), Mask = rgb(20, 20, 20), Sack = rgb(200, 40, 160),
			Pants = rgb(40, 40, 46), Boot = rgb(20, 20, 20), Hand = rgb(255, 80, 80), Eyes = rgb(255, 255, 255), Pupils = rgb(255, 0, 0),
		},
		Neon = { "Pupils" },
	},
	Skater = {
		Colors = {
			Coat = rgb(250, 250, 250), Sleeve = rgb(30, 30, 34), Hat = rgb(255, 60, 140), Mask = rgb(30, 30, 34), Sack = rgb(60, 220, 255),
			Pants = rgb(70, 90, 160), Boot = rgb(250, 250, 250), Belt = rgb(255, 60, 140), Beard = rgb(250, 220, 120),
		},
		Extras = { "Board" },
	},
	Suit = {
		Colors = {
			Coat = rgb(190, 60, 40), Sleeve = rgb(190, 60, 40), Helmet = rgb(190, 60, 40), Hat = rgb(190, 60, 40), Pouches = rgb(230, 190, 60),
			Rifle = rgb(30, 30, 34), Pants = rgb(140, 40, 30), Boot = rgb(60, 60, 66), Belt = rgb(230, 190, 60), Hand = rgb(60, 60, 66),
			Eyes = rgb(120, 255, 255), Pupils = rgb(120, 255, 255), Buckle = rgb(120, 255, 255),
		},
		Neon = { "Eyes", "Pupils", "Buckle" },
		Metal = { "Coat", "Sleeve", "Helmet", "Hat", "Pants", "Boot", "Hand" },
		Extras = { "Pack" },
		Light = rgb(120, 255, 255),
	},
	Howitzer = {
		Colors = {
			Body = rgb(86, 96, 62), Treads = rgb(24, 24, 22), Wheels = rgb(50, 54, 40), Trim = rgb(40, 44, 30), Lights = rgb(255, 200, 80),
			Tube = rgb(40, 44, 34), Brake = rgb(30, 30, 28), Hatch = rgb(60, 68, 44), CmdrHat = rgb(86, 96, 62),
		},
		Neon = { "Lights" },
		Metal = { "Tube", "Brake" },
		Extras = { "LongBarrel" },
	},
	Mech = {
		Colors = {
			Coat = rgb(70, 78, 92), Sleeve = rgb(52, 58, 70), Pad = rgb(230, 170, 30), Hat = rgb(52, 58, 70), Pants = rgb(52, 58, 70),
			Boot = rgb(34, 38, 46), Belt = rgb(230, 170, 30), Spikes = rgb(34, 38, 46), Mace = rgb(255, 80, 40), Hand = rgb(34, 38, 46),
			Skin = rgb(40, 44, 52), Nose = rgb(255, 60, 40), Beard = rgb(40, 44, 52), Fangs = rgb(200, 205, 215), Eyes = rgb(255, 60, 40),
			Brows = rgb(230, 170, 30), Buckle = rgb(255, 60, 40),
		},
		Neon = { "Mace", "Eyes", "Nose", "Buckle" },
		Metal = { "Coat", "Sleeve", "Pad", "Hat", "Pants", "Boot", "Spikes", "Hand", "Skin", "Beard" },
		Extras = { "Cannons", "Dome" },
		Light = rgb(255, 80, 40),
	},
	Cruiser = {
		Colors = {
			Body = rgb(60, 66, 78), Treads = rgb(16, 16, 18), Wheels = rgb(40, 44, 52), Trim = rgb(230, 170, 30), Lights = rgb(255, 240, 180),
			Tube = rgb(30, 32, 38), Brake = rgb(230, 170, 30), Hatch = rgb(40, 44, 52), Spikes = rgb(200, 205, 215), CmdrHat = rgb(20, 20, 26),
		},
		Neon = { "Lights" },
		Metal = { "Body", "Tube", "Hatch", "Spikes" },
		Extras = { "Sponsons" },
	},
	Grasper = {
		Colors = {
			Skin = rgb(150, 170, 150), Hand = rgb(110, 140, 110), Nose = rgb(90, 110, 90), Beard = rgb(60, 70, 60), Brows = rgb(20, 26, 20),
			Hat = rgb(30, 20, 40), Coat = rgb(44, 30, 56), Sleeve = rgb(44, 30, 56), Sack = rgb(24, 16, 30), Mask = rgb(14, 10, 18),
			Pants = rgb(24, 16, 30), Boot = rgb(14, 10, 18), Belt = rgb(14, 10, 18), Eyes = rgb(140, 255, 120), Pupils = rgb(140, 255, 120),
		},
		Neon = { "Eyes", "Pupils" },
		Horns = 0.7,
		HornColor = rgb(30, 20, 40),
		Light = rgb(140, 255, 120),
	},
	Grimbold = {
		Colors = {
			Coat = rgb(60, 70, 40), Sleeve = rgb(60, 70, 40), Pad = rgb(110, 60, 30), Hat = rgb(90, 20, 20), Pants = rgb(40, 36, 30),
			Boot = rgb(20, 18, 16), Belt = rgb(110, 60, 30), Spikes = rgb(200, 205, 215), Mace = rgb(130, 135, 145), Beard = rgb(200, 200, 200),
			Eyes = rgb(255, 60, 40), Buckle = GOLD,
		},
		Neon = { "Eyes", "Buckle" },
		Metal = { "Mace", "Spikes", "Pad" },
		Extras = { "Crown" },
	},
	Krumpus = {
		Colors = {
			Body = rgb(96, 30, 30), Treads = rgb(16, 16, 18), Wheels = rgb(60, 20, 20), Trim = GOLD, Lights = rgb(255, 240, 180),
			Tube = rgb(30, 30, 34), Brake = GOLD, Hatch = rgb(60, 20, 20), Spikes = GOLD, CmdrHat = rgb(96, 30, 30), CmdrBeard = rgb(120, 125, 135),
			CmdrBand = GOLD, CmdrArms = rgb(96, 30, 30),
		},
		Neon = { "Lights", "CmdrBand" },
		Metal = { "Body", "Tube", "Hatch", "Spikes", "Trim", "Brake", "CmdrBeard" },
		Extras = { "Sponsons", "Crown" },
		Light = GOLD,
	},
	Skullwrench = {
		Colors = {
			Coat = rgb(26, 28, 34), Sleeve = rgb(26, 28, 34), Pad = rgb(160, 255, 60), Hat = rgb(26, 28, 34), Pants = rgb(26, 28, 34),
			Boot = rgb(14, 15, 18), Belt = rgb(160, 255, 60), Spikes = rgb(160, 255, 60), Mace = rgb(160, 255, 60), Hand = rgb(14, 15, 18),
			Skin = rgb(235, 225, 200), Nose = rgb(20, 20, 20), Beard = rgb(26, 28, 34), Fangs = rgb(235, 225, 200), Eyes = rgb(160, 255, 60),
			Brows = rgb(20, 20, 20), Buckle = rgb(160, 255, 60),
		},
		Neon = { "Mace", "Eyes", "Buckle", "Spikes", "Belt", "Pad" },
		Metal = { "Coat", "Sleeve", "Hat", "Pants", "Boot", "Hand", "Beard" },
		Extras = { "Cannons", "Dome", "Crown" },
		Light = rgb(160, 255, 60),
	},
	Malgrim = {
		Colors = {
			Skin = rgb(90, 14, 14), Hand = rgb(90, 14, 14), Nose = rgb(50, 6, 6), Coat = rgb(20, 6, 6), Sleeve = rgb(20, 6, 6),
			Beard = rgb(10, 4, 4), Hat = rgb(10, 4, 4), Pad = rgb(10, 4, 4), Pants = rgb(10, 4, 4), Boot = rgb(6, 2, 2), Belt = EMBER,
			Spikes = EMBER, Mace = rgb(255, 70, 20), Fangs = BONE, Eyes = rgb(255, 230, 60), Buckle = EMBER, Brows = EMBER,
		},
		Neon = { "Spikes", "Mace", "Eyes", "Buckle", "Belt", "Brows" },
		Horns = 2,
		HornCount = 4,
		HornColor = BONE,
		Wings = 1.6,
		Fire = 16,
		Light = EMBER,
		Extras = { "Crown" },
	},
	Zargothrax = {
		Colors = {
			Skin = rgb(24, 10, 40), Hand = rgb(24, 10, 40), Nose = rgb(12, 4, 22), Coat = rgb(8, 4, 14), Sleeve = rgb(8, 4, 14),
			Beard = rgb(40, 16, 70), Hat = rgb(8, 4, 14), Pad = rgb(8, 4, 14), Pants = rgb(8, 4, 14), Boot = rgb(4, 2, 8), Belt = rgb(190, 80, 255),
			Spikes = rgb(190, 80, 255), Mace = rgb(190, 80, 255), Fangs = rgb(230, 210, 255), Eyes = rgb(255, 255, 255), Buckle = rgb(190, 80, 255),
			Brows = rgb(190, 80, 255),
		},
		Neon = { "Spikes", "Mace", "Eyes", "Buckle", "Belt", "Brows" },
		Horns = 2.2,
		HornCount = 4,
		HornColor = rgb(10, 4, 18),
		Wings = 1.8,
		Fire = 10,
		Light = rgb(190, 80, 255),
		Extras = { "Crown" },
	},
	Raider = {
		Colors = {
			Coat = rgb(38, 46, 34), Sleeve = rgb(38, 46, 34), Hat = rgb(52, 64, 42), Mask = rgb(14, 14, 16), Sack = rgb(84, 92, 60),
			Pants = rgb(30, 34, 28), Boot = rgb(18, 18, 18), Belt = rgb(18, 18, 18), Beard = rgb(70, 60, 50),
		},
	},
	Commando = {
		Colors = {
			Coat = rgb(22, 23, 27), Sleeve = rgb(22, 23, 27), Helmet = rgb(12, 12, 15), Hat = rgb(12, 12, 15), Pouches = rgb(46, 48, 54),
			Rifle = rgb(8, 8, 10), Pants = rgb(18, 19, 22), Boot = rgb(8, 8, 8), Belt = rgb(46, 48, 54), Beard = rgb(40, 40, 44),
			Eyes = rgb(255, 40, 40), Pupils = rgb(255, 40, 40),
		},
		Neon = { "Eyes", "Pupils" },
	},
	Exo = {
		Colors = {
			Coat = rgb(128, 138, 152), Sleeve = rgb(128, 138, 152), Pad = rgb(58, 64, 76), Hat = rgb(58, 64, 76), Pants = rgb(58, 64, 76),
			Boot = rgb(40, 44, 52), Belt = rgb(40, 44, 52), Spikes = rgb(200, 205, 215), Mace = rgb(80, 230, 255), Eyes = rgb(80, 230, 255),
			Buckle = rgb(80, 230, 255),
		},
		Neon = { "Mace", "Eyes", "Buckle" },
		Metal = { "Coat", "Sleeve", "Pad", "Hat", "Pants", "Boot", "Spikes" },
		Light = rgb(80, 230, 255),
	},
	Siege = {
		Colors = {
			Body = rgb(44, 48, 56), Treads = rgb(14, 14, 16), Wheels = rgb(60, 64, 72), Trim = rgb(170, 30, 30), Lights = rgb(255, 40, 40),
			Tube = rgb(24, 26, 30), Brake = rgb(170, 30, 30), Hatch = rgb(30, 32, 38), Spikes = rgb(200, 205, 215), CmdrHat = rgb(12, 12, 15),
		},
		Neon = { "Lights" },
		Metal = { "Body", "Tube", "Spikes", "Hatch" },
	},
	Imp = {
		Colors = {
			Skin = rgb(205, 45, 35), Hand = rgb(205, 45, 35), Nose = rgb(150, 20, 20), Beard = rgb(30, 10, 10), Brows = rgb(20, 5, 5),
			Hat = rgb(34, 10, 10), Coat = rgb(70, 12, 12), Sleeve = rgb(70, 12, 12), Sack = rgb(40, 8, 8), Mask = rgb(20, 5, 5),
			Pants = rgb(30, 8, 8), Boot = rgb(15, 5, 5), Belt = rgb(15, 5, 5), Eyes = rgb(255, 230, 60), Pupils = rgb(10, 0, 0),
		},
		Neon = { "Eyes" },
		Horns = 0.8,
		HornColor = rgb(30, 10, 10),
		Fire = 2,
	},
	Cultist = {
		Colors = {
			Coat = rgb(110, 10, 22), Sleeve = rgb(110, 10, 22), Helmet = rgb(34, 6, 10), Hat = rgb(34, 6, 10), Pants = rgb(40, 6, 10),
			Skin = rgb(175, 70, 60), Hand = rgb(175, 70, 60), Nose = rgb(140, 40, 35), Beard = rgb(22, 22, 24), Pouches = rgb(15, 5, 5),
			Belt = rgb(15, 5, 5), Boot = rgb(15, 5, 5), Rifle = EMBER, Eyes = rgb(255, 150, 40), Pupils = rgb(255, 150, 40), Buckle = EMBER,
		},
		Neon = { "Rifle", "Eyes", "Pupils", "Buckle" },
		Horns = 1,
		HornColor = BONE,
		Light = EMBER,
	},
	Fiend = {
		Colors = {
			Skin = rgb(120, 24, 20), Hand = rgb(120, 24, 20), Nose = rgb(90, 14, 12), Coat = rgb(32, 12, 12), Sleeve = rgb(32, 12, 12),
			Beard = rgb(16, 6, 6), Hat = rgb(20, 8, 8), Pad = rgb(20, 8, 8), Pants = rgb(20, 8, 8), Boot = rgb(10, 4, 4), Belt = rgb(10, 4, 4),
			Spikes = EMBER, Mace = rgb(255, 70, 20), Fangs = BONE, Eyes = rgb(255, 230, 60), Buckle = EMBER,
		},
		Neon = { "Spikes", "Mace", "Eyes", "Buckle" },
		Horns = 1.4,
		HornColor = BONE,
		Wings = 1,
		Fire = 6,
		Light = EMBER,
	},
	HellEngine = {
		Colors = {
			Body = rgb(28, 10, 10), Treads = rgb(255, 90, 20), Wheels = rgb(16, 6, 6), Trim = rgb(110, 14, 14), Lights = rgb(255, 200, 60),
			Tube = rgb(18, 18, 20), Brake = rgb(255, 90, 20), Hatch = rgb(16, 6, 6), Spikes = EMBER, CmdrSkin = rgb(205, 45, 35),
			CmdrNose = rgb(150, 20, 20), CmdrHat = rgb(20, 6, 6), CmdrBeard = rgb(20, 6, 6), CmdrArms = rgb(70, 12, 12), CmdrEyes = rgb(255, 230, 60),
			CmdrBand = EMBER,
		},
		Neon = { "Treads", "Lights", "Brake", "Spikes", "CmdrEyes", "CmdrBand" },
		Metal = { "Body", "Tube", "Hatch" },
		Horns = 1,
		HornColor = BONE,
		Fire = 10,
		Light = EMBER,
	},
	Archdemon = {
		Colors = {
			Skin = rgb(40, 6, 12), Hand = rgb(40, 6, 12), Nose = rgb(25, 3, 8), Coat = rgb(12, 2, 4), Sleeve = rgb(12, 2, 4),
			Beard = rgb(70, 10, 8), Hat = rgb(12, 2, 4), Pad = rgb(12, 2, 4), Pants = rgb(12, 2, 4), Boot = rgb(6, 1, 2), Belt = rgb(255, 60, 20),
			Spikes = rgb(255, 60, 20), Mace = rgb(255, 60, 20), Fangs = rgb(255, 240, 220), Eyes = rgb(255, 255, 255), Buckle = rgb(255, 60, 20),
			Brows = rgb(255, 120, 30),
		},
		Neon = { "Spikes", "Mace", "Eyes", "Buckle", "Belt", "Brows" },
		Horns = 1.9,
		HornCount = 4,
		HornColor = rgb(20, 4, 6),
		Wings = 1.5,
		Fire = 14,
		Light = rgb(255, 60, 20),
	},
}

-- Welds an extra piece onto one of the rig's parts, so it follows the animation
local function accessory(model: Model, anchor: BasePart, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?): Part
	local p = Instance.new("Part")
	p.Name = "Accessory"
	p.Size = size
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.Massless = true
	p.CastShadow = false
	p.CollisionGroup = "Gnomes"
	p.CFrame = cf
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = anchor
	weld.Part1 = p
	weld.Parent = p
	p.Parent = model
	return p
end

-- A curved horn out of three tapering segments
local function horn(model: Model, head: BasePart, root: BasePart, side: number, back: number, scale: number, color: Color3)
	local up, right, forward = root.CFrame.UpVector, root.CFrame.RightVector, root.CFrame.LookVector
	local h = (head.Size.X + head.Size.Y + head.Size.Z) / 3
	local pos = head.Position + up * h * 0.34 + right * side * h * 0.3 - forward * back * h * 0.3
	local length = h * 0.34 * scale
	for i = 1, 3 do
		local dir = (right * side * (0.85 - 0.4 * i) + up * (0.45 + 0.25 * i) - forward * back * 0.3).Unit
		local thick = h * 0.2 * scale * (1.15 - 0.3 * i)
		local mid = pos + dir * length / 2
		accessory(model, head, Vector3.new(thick, thick, length * 1.1), CFrame.lookAt(mid, mid + dir), color)
		pos += dir * length
	end
end

-- A pair of leathery wings behind the shoulders
local function wings(model: Model, torso: BasePart, root: BasePart, scale: number)
	local up, right, forward = root.CFrame.UpVector, root.CFrame.RightVector, root.CFrame.LookVector
	local t = (torso.Size.X + torso.Size.Y + torso.Size.Z) / 3
	local span = t * 1.25 * scale
	local membrane = rgb(70, 8, 12)
	for _, side in { -1, 1 } do
		local shoulder = torso.Position + up * t * 0.3 - forward * t * 0.45 + right * side * t * 0.2
		local armDir = (right * side * 0.75 + up * 0.6 - forward * 0.25).Unit
		local elbow = shoulder + armDir * span
		local tipDir = (right * side * 0.85 - up * 0.45 - forward * 0.25).Unit
		local tip = elbow + tipDir * span
		-- Bones
		accessory(model, torso, Vector3.new(t * 0.09, t * 0.09, span), CFrame.lookAt((shoulder + elbow) / 2, elbow), rgb(25, 5, 8))
		accessory(model, torso, Vector3.new(t * 0.07, t * 0.07, span), CFrame.lookAt((elbow + tip) / 2, tip), rgb(25, 5, 8))
		-- Membrane panels hanging off each bone
		local inner = (shoulder + elbow) / 2 - up * span * 0.3
		accessory(model, torso, Vector3.new(0.08, span * 0.75, span * 0.95), CFrame.lookAt(inner, inner + armDir, up), membrane).Transparency = 0.15
		local outer = (elbow + tip) / 2 - up * span * 0.2
		accessory(model, torso, Vector3.new(0.08, span * 0.6, span * 0.9), CFrame.lookAt(outer, outer + tipDir, up), membrane).Transparency = 0.15
	end
end

local STEEL = rgb(46, 50, 58)

local function barrel(model: Model, anchor: BasePart, from: Vector3, dir: Vector3, length: number, thick: number, color: Color3, material: Enum.Material?): Part
	local mid = from + dir * length / 2
	local p = accessory(model, anchor, Vector3.new(length, thick, thick), CFrame.lookAt(mid, mid + dir) * CFrame.Angles(0, math.pi / 2, 0), color, material or Enum.Material.Metal)
	p.Shape = Enum.PartType.Cylinder
	return p
end

-- The hardware that turns a gnome into a skater, a mech or a land cruiser
local function extras(model: Model, root: BasePart, kind: Config.GnomeKind, extra: string, head: BasePart?, torso: BasePart?, named: { [string]: BasePart })
	local up, right, forward = root.CFrame.UpVector, root.CFrame.RightVector, root.CFrame.LookVector
	local s = kind.Scale
	local look = LOOKS[kind.Id]
	local glow = look.Light or EMBER
	if extra == "Board" then
		local cf, size = model:GetBoundingBox()
		local deck = Vector3.new(root.Position.X, cf.Position.Y - size.Y / 2 + 0.12 * s, root.Position.Z)
		accessory(model, root, Vector3.new(1.1 * s, 0.14 * s, 3.2 * s), CFrame.lookAt(deck, deck + forward), rgb(255, 60, 140), Enum.Material.Wood)
		accessory(model, root, Vector3.new(1.12 * s, 0.05 * s, 2.2 * s), CFrame.lookAt(deck + up * 0.08 * s, deck + up * 0.08 * s + forward), rgb(20, 20, 22))
		for _, z in { -1, 1 } do
			for _, x in { -1, 1 } do
				local at = deck + forward * z * 1.1 * s + right * x * 0.45 * s - up * 0.14 * s
				local wheel = accessory(model, root, Vector3.new(0.14 * s, 0.3 * s, 0.3 * s), CFrame.lookAt(at, at + forward), rgb(60, 220, 255), Enum.Material.Neon)
				wheel.Shape = Enum.PartType.Cylinder
			end
		end
		model:SetAttribute("Skate", true)
	elseif extra == "Cannons" and torso then
		local t = (torso.Size.X + torso.Size.Y + torso.Size.Z) / 3
		for _, side in { -1, 1 } do
			local at = torso.Position + up * t * 0.62 + right * side * t * 0.72
			accessory(model, torso, Vector3.new(t * 0.5, t * 0.45, t * 0.9), CFrame.lookAt(at, at + forward), STEEL, Enum.Material.Metal)
			for _, dy in { -1, 1 } do
				local tube = barrel(model, torso, at + forward * t * 0.4 + up * dy * t * 0.1, forward, t * 1.1, t * 0.14, rgb(20, 20, 24))
				if side == 1 and dy == 1 then
					local muzzle = Instance.new("Attachment")
					muzzle.Name = "Muzzle"
					muzzle.Parent = tube
					muzzle.WorldPosition = at + forward * t * 1.5
				end
			end
			accessory(model, torso, Vector3.new(t * 0.52, t * 0.08, t * 0.6), CFrame.lookAt(at + up * t * 0.25, at + up * t * 0.25 + forward), glow, Enum.Material.Neon)
		end
	elseif extra == "Dome" and head then
		local h = (head.Size.X + head.Size.Y + head.Size.Z) / 3
		local dome = accessory(model, head, Vector3.one * h * 1.25, CFrame.new(head.Position + up * h * 0.1), glow, Enum.Material.Glass)
		dome.Shape = Enum.PartType.Ball
		dome.Transparency = 0.6
	elseif extra == "Pack" and torso then
		local t = (torso.Size.X + torso.Size.Y + torso.Size.Z) / 3
		local at = torso.Position - forward * t * 0.6 + up * t * 0.15
		accessory(model, torso, Vector3.new(t * 0.9, t * 0.9, t * 0.45), CFrame.lookAt(at, at + forward), STEEL, Enum.Material.Metal)
		for _, side in { -1, 1 } do
			local jet = barrel(model, torso, at + right * side * t * 0.28 - up * t * 0.3, -up, t * 0.5, t * 0.28, glow, Enum.Material.Neon)
			jet.Transparency = 0.1
			-- Shoulder plates
			local pad = torso.Position + up * t * 0.55 + right * side * t * 0.7
			accessory(model, torso, Vector3.new(t * 0.55, t * 0.3, t * 0.7), CFrame.lookAt(pad, pad + forward) * CFrame.Angles(0, 0, -side * 0.35), look.Colors.Coat or STEEL, Enum.Material.Metal)
		end
	elseif extra == "LongBarrel" then
		local tube = named.Tube or root
		local from = tube.Position + up * 0.6 * s
		local dir = (forward + up * 0.45).Unit
		barrel(model, tube, from - dir * 2 * s, dir, 13 * s, 0.9 * s, look.Colors.Tube or STEEL)
		barrel(model, tube, from - dir * 2.2 * s, dir, 4 * s, 1.5 * s, look.Colors.Body or STEEL)
		barrel(model, tube, from + dir * 10.4 * s, dir, 1.2 * s, 1.4 * s, rgb(24, 24, 24))
		-- Trail legs dug in behind
		for _, side in { -1, 1 } do
			local a = root.Position - forward * 3 * s + right * side * 1.5 * s
			local b = root.Position - forward * 9 * s + right * side * 4 * s - up * (root.Size.Y / 2 + 0.6 * s)
			accessory(model, root, Vector3.new(0.5 * s, 0.5 * s, (b - a).Magnitude), CFrame.lookAt((a + b) / 2, b), look.Colors.Body or STEEL, Enum.Material.Metal)
			accessory(model, root, Vector3.new(1.6 * s, 0.3 * s, 1.2 * s), CFrame.lookAt(b, b + forward), rgb(24, 24, 24), Enum.Material.Metal)
		end
	elseif extra == "Sponsons" then
		local hull = named.Body or root
		local w, l, h = root.Size.X, root.Size.Z, root.Size.Y
		for _, side in { -1, 1 } do
			for _, along in { -0.18, 0.22 } do
				local at = root.Position + right * side * w * 0.52 + forward * l * along + up * h * 0.25
				accessory(model, hull, Vector3.new(w * 0.2, h * 0.5, l * 0.16), CFrame.lookAt(at, at + forward), look.Colors.Body or STEEL, Enum.Material.Metal)
				barrel(model, hull, at + forward * l * 0.06, forward, l * 0.26, h * 0.12, rgb(20, 20, 24))
			end
		end
		-- Bridge tower with a lit window band, and a stack
		local bridge = root.Position - forward * l * 0.3 + up * h * 1.25
		accessory(model, hull, Vector3.new(w * 0.5, h * 1.1, l * 0.2), CFrame.lookAt(bridge, bridge + forward), look.Colors.Hatch or STEEL, Enum.Material.Metal)
		accessory(model, hull, Vector3.new(w * 0.52, h * 0.16, l * 0.21), CFrame.lookAt(bridge + up * h * 0.25, bridge + up * h * 0.25 + forward), rgb(255, 240, 180), Enum.Material.Neon)
		barrel(model, hull, bridge - forward * l * 0.08 + up * h * 0.5, up, h * 0.9, w * 0.1, rgb(20, 20, 24))
	elseif extra == "Crown" then
		local anchor = head or named.CmdrHat or root
		local h = if head then (head.Size.X + head.Size.Y + head.Size.Z) / 3 else 1.2 * s
		local top = anchor.Position + up * h * (if head then 0.62 else 0.9)
		local band = barrel(model, anchor, top - up * h * 0.08, up, h * 0.16, h * 0.9, GOLD, Enum.Material.Neon)
		band.Transparency = 0.1
		for i = 0, 5 do
			local a = i / 6 * math.pi * 2
			local at = top + (right * math.cos(a) + forward * math.sin(a)) * h * 0.38 + up * h * 0.22
			accessory(model, anchor, Vector3.new(h * 0.12, h * 0.5, h * 0.12), CFrame.lookAt(at, at + forward), GOLD, Enum.Material.Neon)
		end
	end
end

local function restyle(model: Model, root: BasePart, kind: Config.GnomeKind)
	local look = LOOKS[kind.Id]
	if not look then
		return
	end
	local head: BasePart? = nil
	local torso: BasePart? = nil
	local named: { [string]: BasePart } = {}
	local painted = false
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d ~= root then
			local key = string.match(d.Name, "_(%w+)$")
			if key then
				painted = true
				named[key] = d
				local color = look.Colors[key]
				if color then
					d.Color = color
				end
				if look.Neon and table.find(look.Neon, key) then
					d.Material = Enum.Material.Neon
				elseif look.Metal and table.find(look.Metal, key) then
					d.Material = Enum.Material.Metal
				end
				if key == "Skin" or key == "CmdrSkin" then
					head = d
				elseif key == "Coat" or (d.Name == "Hull_Body") then
					torso = d
				end
			end
		end
	end
	if not painted then
		-- No rigs in this place: the fallback models are unnamed blocks, so just darken them
		local tint = look.Colors.Coat or look.Colors.Body or rgb(60, 10, 10)
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") and d ~= root then
				d.Color = d.Color:Lerp(tint, 0.6)
			end
		end
		return
	end
	if head and look.Horns then
		local color = look.HornColor or BONE
		horn(model, head, root, -1, 0, look.Horns, color)
		horn(model, head, root, 1, 0, look.Horns, color)
		if (look.HornCount or 2) >= 4 then
			horn(model, head, root, -1, 1.4, look.Horns * 0.75, color)
			horn(model, head, root, 1, 1.4, look.Horns * 0.75, color)
		end
	end
	if torso and look.Wings then
		wings(model, torso, root, look.Wings)
	end
	for _, extra in look.Extras or {} do
		extras(model, root, kind, extra, head, torso, named)
	end
	if torso and look.Fire then
		local fire = Instance.new("Fire")
		fire.Size = look.Fire
		fire.Heat = 12
		fire.Color = rgb(255, 120, 30)
		fire.SecondaryColor = rgb(160, 20, 10)
		fire.Parent = torso
	end
	if torso and look.Light then
		local light = Instance.new("PointLight")
		light.Color = look.Light
		light.Range = 8 + 4 * kind.Scale
		light.Brightness = 1.5
		light.Parent = torso
	end
end

-- The Blender-made, jointed models (animated client-side by GnomeAnimator)
local function buildFromRig(kind: Config.GnomeKind, at: Vector3, facing: Vector3): (Model?, BasePart?, number)
	local folder = ServerStorage:FindFirstChild("GnomeRigs")
	local template = folder and folder:FindFirstChild(Config.GnomeBase(kind))
	if not template or not template:IsA("Model") or not template.PrimaryPart then
		return nil, nil, 0
	end
	local model = template:Clone()
	model.Name = kind.Name
	if kind.Scale ~= 1 then
		model:ScaleTo(kind.Scale)
	end
	local root = model.PrimaryPart :: BasePart
	local hipHeight = ((template:GetAttribute("HipHeight") :: number?) or 1) * kind.Scale
	local pos = Vector3.new(at.X, GROUND_Y + hipHeight + root.Size.Y / 2, at.Z)
	model:PivotTo(CFrame.lookAt(pos, pos + flat(facing)))
	return model, root, hipHeight
end

local function buildGnome(kind: Config.GnomeKind, at: Vector3, facing: Vector3): (Model, BasePart, Humanoid, number)
	local model, root, hipHeight = buildFromRig(kind, at, facing)
	if not model or not root then
		model, root, hipHeight = buildLegacy(kind, at, facing)
	end
	assert(model and root)
	restyle(model, root, kind)
	if kind.Tint then
		-- Special wave: the whole gnome is dipped in it, eyes and glowing bits excepted
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") and d ~= root and d.Material ~= Enum.Material.Neon then
				d.Color = d.Color:Lerp(kind.Tint, 0.78)
				if kind.TintMaterial then
					d.Material = kind.TintMaterial
				end
			end
		end
		if kind.Sparkle then
			local sparkles = Instance.new("Sparkles")
			sparkles.SparkleColor = kind.Tint
			sparkles.Parent = root
		end
	end

	local humanoid = Instance.new("Humanoid")
	humanoid.HipHeight = hipHeight
	humanoid.WalkSpeed = kind.Speed
	humanoid.JumpPower = 0
	humanoid.UseJumpPower = true
	humanoid.MaxHealth = 1e9
	humanoid.Health = 1e9
	humanoid.BreakJointsOnDeath = false
	humanoid.RequiresNeck = false
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	for _, state in { Enum.HumanoidStateType.Climbing, Enum.HumanoidStateType.Swimming, Enum.HumanoidStateType.FallingDown, Enum.HumanoidStateType.Ragdoll, Enum.HumanoidStateType.Jumping, Enum.HumanoidStateType.Seated } do
		humanoid:SetStateEnabled(state, false)
	end
	humanoid.Parent = model

	model:SetAttribute("Gnome", Config.GnomeBase(kind)) -- what the client animates it as
	model:SetAttribute("GnomeKind", kind.Id)
	model:SetAttribute("Action", "")
	CollectionService:AddTag(model, "Gnome")
	return model, root, humanoid, hipHeight
end

-- ── Things that fly ──────────────────────────────────────────────────────
-- Gyrocopters, balloons, planes, airships, a carrier and dragons. They are
-- built here from plain parts (facing -Z, around a root at the middle of the
-- hull) and hang from a LinearVelocity and an AlignOrientation instead of
-- walking on a Humanoid. Propellers and wings are Motor6Ds named Spin and
-- Flap that client/GnomeAnimator turns.

type AirLook = {
	Hull: Color3,
	Trim: Color3,
	Dark: Color3,
	Glow: Color3,
	Hat: Color3,
	Metal: boolean?, -- plated hull
	Neon: boolean?, -- the trim glows
	Fire: number?,
	Wings: number?, -- planes: how many stacked
	Twin: boolean?, -- planes: an engine on each wing and a bomb bay
	Jet: boolean?,
	Pods: boolean?, -- copters: rocket pods
	Skull: boolean?, -- balloons: the envelope has a face
	Crown: boolean?,
}

local AIR_LOOKS: { [string]: AirLook } = {
	Gyro = { Hull = rgb(200, 60, 50), Trim = rgb(240, 200, 70), Dark = rgb(50, 50, 56), Glow = rgb(255, 230, 150), Hat = rgb(220, 40, 40) },
	Gunship = { Hull = rgb(58, 66, 52), Trim = rgb(34, 38, 32), Dark = rgb(22, 22, 24), Glow = rgb(255, 60, 40), Hat = rgb(40, 50, 36), Metal = true, Pods = true },
	Balloon = { Hull = rgb(220, 50, 50), Trim = rgb(250, 220, 90), Dark = rgb(120, 84, 50), Glow = rgb(255, 170, 60), Hat = rgb(60, 90, 200) },
	Lantern = { Hull = rgb(120, 235, 110), Trim = rgb(30, 20, 40), Dark = rgb(24, 16, 30), Glow = rgb(140, 255, 120), Hat = rgb(30, 20, 40), Skull = true, Fire = 6 },
	Biplane = { Hull = rgb(70, 110, 70), Trim = rgb(230, 200, 90), Dark = rgb(40, 40, 44), Glow = rgb(255, 230, 150), Hat = rgb(110, 70, 40), Wings = 2 },
	Bomber = { Hull = rgb(84, 92, 72), Trim = rgb(52, 58, 46), Dark = rgb(26, 26, 28), Glow = rgb(255, 200, 80), Hat = rgb(60, 75, 40), Wings = 1, Twin = true },
	Jet = { Hull = rgb(120, 130, 146), Trim = rgb(230, 170, 30), Dark = rgb(30, 32, 38), Glow = rgb(80, 230, 255), Hat = rgb(30, 32, 38), Jet = true, Metal = true },
	Baron = { Hull = rgb(190, 20, 24), Trim = rgb(24, 22, 22), Dark = rgb(30, 26, 26), Glow = GOLD, Hat = rgb(24, 22, 22), Wings = 3, Crown = true },
	Zeppelin = { Hull = rgb(156, 154, 140), Trim = rgb(150, 30, 30), Dark = rgb(64, 52, 40), Glow = rgb(255, 220, 140), Hat = rgb(150, 30, 30) },
	Dreadnought = { Hull = rgb(58, 64, 76), Trim = rgb(230, 170, 30), Dark = rgb(28, 30, 36), Glow = rgb(255, 60, 40), Hat = rgb(28, 30, 36), Metal = true },
	Ark = { Hull = rgb(26, 8, 10), Trim = rgb(255, 50, 10), Dark = rgb(12, 4, 6), Glow = rgb(255, 200, 60), Hat = rgb(12, 4, 6), Neon = true, Fire = 12 },
	Carrier = { Hull = rgb(70, 78, 92), Trim = rgb(52, 58, 70), Dark = rgb(30, 32, 38), Glow = rgb(255, 200, 60), Hat = rgb(30, 32, 38), Metal = true },
	Drake = { Hull = rgb(170, 40, 24), Trim = rgb(240, 150, 50), Dark = rgb(70, 12, 10), Glow = rgb(255, 230, 60), Hat = BONE },
	Wyrm = { Hull = rgb(32, 28, 30), Trim = rgb(255, 90, 20), Dark = rgb(16, 13, 13), Glow = rgb(255, 150, 40), Hat = rgb(16, 13, 13), Neon = true, Fire = 5 },
	Ignarax = { Hull = rgb(36, 6, 10), Trim = rgb(255, 70, 20), Dark = rgb(14, 2, 4), Glow = rgb(255, 255, 255), Hat = GOLD, Neon = true, Fire = 12, Crown = true },
}

-- How much room a kind takes up, for blasts, aim and health bars
local AIR_SIZE: { [string]: { Radius: number, Top: number } } = {
	Copter = { Radius = 2.4, Top = 6 },
	Balloon = { Radius = 2.5, Top = 15.5 },
	Plane = { Radius = 3, Top = 4 },
	Airship = { Radius = 8, Top = 7 },
	Carrier = { Radius = 16, Top = 11 },
	Dragon = { Radius = 3.5, Top = 4.5 },
}

local function bodyRadius(kind: Config.GnomeKind): number
	local base = Config.GnomeBase(kind)
	local air = if kind.Flies then AIR_SIZE[base] else nil
	if air then
		return air.Radius * kind.Scale
	end
	return if base == "Tank" then 5 else kind.Scale
end

local function airPart(model: Model, anchor: BasePart, root: BasePart, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Size = size
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	if shape then
		p.Shape = shape
	end
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = false
	p.CanTouch = false
	p.Massless = true
	p.CastShadow = false
	p.CollisionGroup = "Gnomes"
	p.CFrame = root.CFrame * offset
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = anchor
	weld.Part1 = p
	weld.Parent = p
	p.Parent = model
	return p
end

local function airBall(model: Model, anchor: BasePart, root: BasePart, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material?): Part
	local p = airPart(model, anchor, root, size, offset, color, material)
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = p
	return p
end

local function lookAlong(from: Vector3, to: Vector3): CFrame
	local dir = (to - from).Unit
	return CFrame.lookAt((from + to) / 2, to, if math.abs(dir.Y) > 0.98 then Vector3.zAxis else Vector3.yAxis)
end

-- A round bar between two points (root space)
local function airTube(model: Model, anchor: BasePart, root: BasePart, from: Vector3, to: Vector3, thick: number, color: Color3, material: Enum.Material?): Part
	local size = Vector3.new((to - from).Magnitude, thick, thick)
	return airPart(model, anchor, root, size, lookAlong(from, to) * CFrame.Angles(0, math.pi / 2, 0), color, material, Enum.PartType.Cylinder)
end

-- ...and a square one
local function airBeam(model: Model, anchor: BasePart, root: BasePart, from: Vector3, to: Vector3, thick: number, color: Color3, material: Enum.Material?): Part
	return airPart(model, anchor, root, Vector3.new(thick, thick, (to - from).Magnitude), lookAlong(from, to), color, material)
end

-- Hands a part over from its weld to a joint the client animates
local function airJoint(name: string, root: BasePart, p: BasePart, pivot: CFrame, attributes: { [string]: any }): Motor6D
	for _, child in p:GetChildren() do
		if child:IsA("WeldConstraint") then
			child:Destroy()
		end
	end
	local joint = Instance.new("Motor6D")
	joint.Name = name
	joint.Part0 = root
	joint.Part1 = p
	joint.C0 = pivot
	joint.C1 = p.CFrame:ToObjectSpace(root.CFrame * pivot)
	for key, value in attributes do
		joint:SetAttribute(key, value)
	end
	joint.Parent = root
	return joint
end

-- A propeller or rotor: a hub with blades across `axis`, spinning on it
local function airProp(model: Model, root: BasePart, at: Vector3, axis: Vector3, span: number, color: Color3, rate: number, bars: number?)
	local hub = airTube(model, root, root, at - axis * span * 0.04, at + axis * span * 0.04, span * 0.1, color, Enum.Material.Metal)
	local side = if math.abs(axis.Y) > 0.9 then Vector3.xAxis else axis:Cross(Vector3.yAxis).Unit
	local n = bars or 2
	for i = 0, n - 1 do
		local dir = CFrame.fromAxisAngle(axis, i * math.pi / n):VectorToWorldSpace(side)
		airPart(model, hub, root, Vector3.new(span * 0.08, math.max(span * 0.012, 0.06), span), CFrame.fromMatrix(at, axis:Cross(dir), axis, dir), color)
	end
	airJoint("Spin", root, hub, CFrame.new(at), { Axis = axis, Rate = rate })
end

local function airMuzzle(root: BasePart, at: Vector3): Attachment
	local muzzle = Instance.new("Attachment")
	muzzle.Name = "Muzzle"
	muzzle.Position = at
	muzzle.Parent = root
	return muzzle
end

local function airLight(parent: Instance, color: Color3, range: number)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = 1.5
	light.Parent = parent
end

local function airRoot(model: Model, size: Vector3, cf: CFrame): Part
	local root = makeRoot(model, size, cf)
	root.CanCollide = false
	return root
end

local V3 = Vector3.new

local function buildCopter(model: Model, root: BasePart, s: number, look: AirLook)
	local hullMat = if look.Metal then Enum.Material.Metal else nil
	airBall(model, root, root, V3(2.6, 2.4, 3.8) * s, CFrame.new(0, 0, -0.3 * s), look.Hull, hullMat)
	local glass = airBall(model, root, root, V3(2.2, 1.7, 2.2) * s, CFrame.new(0, 0.25 * s, -1.5 * s), look.Glow, Enum.Material.Glass)
	glass.Transparency = 0.5
	gnomeHead(model, root, CFrame.new(0, 1.5 * s, -0.4 * s), 0.8 * s, look.Hat, look.Metal == true)
	-- Tail boom, fin and tail rotor
	airBeam(model, root, root, V3(0, 0.2, 1.2) * s, V3(0, 0.5, 5.8) * s, 0.45 * s, look.Dark, hullMat)
	airPart(model, root, root, V3(0.2, 1.9, 1.3) * s, CFrame.new(0, 1.1 * s, 5.6 * s), look.Trim)
	airProp(model, root, V3(0.4, 1.1, 5.6) * s, Vector3.xAxis, 1.9 * s, look.Dark, 55)
	-- Skids
	for _, x in { -1.15, 1.15 } do
		airBeam(model, root, root, V3(x, -1.75, -2.3) * s, V3(x, -1.75, 1.9) * s, 0.22 * s, look.Dark)
		for _, z in { -1.2, 0.9 } do
			airBeam(model, root, root, V3(x * 0.8, -0.9, z) * s, V3(x, -1.75, z) * s, 0.16 * s, look.Dark)
		end
	end
	-- Mast and main rotor
	airTube(model, root, root, V3(0, 1, 0.9) * s, V3(0, 3.9, 0.9) * s, 0.3 * s, look.Dark, Enum.Material.Metal)
	airProp(model, root, V3(0, 4, 0.9) * s, Vector3.yAxis, 9.5 * s, look.Dark, 38)
	-- Chin gun
	airTube(model, root, root, V3(0.9, -0.95, -1.4) * s, V3(0.9, -0.95, -3.2) * s, 0.24 * s, rgb(20, 20, 24), Enum.Material.Metal)
	airMuzzle(root, V3(0.9, -0.95, -3.3) * s)
	airPart(model, root, root, V3(2.7, 0.14, 0.3) * s, CFrame.new(0, -0.55 * s, -1.75 * s), look.Glow, Enum.Material.Neon)
	if look.Pods then
		airPart(model, root, root, V3(5.4, 0.2, 1.1) * s, CFrame.new(0, -0.5 * s, 0.3 * s), look.Trim, hullMat)
		for _, x in { -2.5, 2.5 } do
			airTube(model, root, root, V3(x, -0.9, -0.7) * s, V3(x, -0.9, 1.3) * s, 0.8 * s, look.Dark, Enum.Material.Metal)
			airTube(model, root, root, V3(x, -0.9, -0.75) * s, V3(x, -0.9, -0.7) * s, 0.6 * s, look.Glow, Enum.Material.Neon)
		end
		airLight(root, look.Glow, 14)
	end
end

local function buildBalloon(model: Model, root: BasePart, s: number, look: AirLook)
	local bag = if look.Skull then Enum.Material.Neon else Enum.Material.Fabric
	airPart(model, root, root, V3(2.4, 1.6, 2.4) * s, CFrame.new(), look.Dark, Enum.Material.WoodPlanks)
	airPart(model, root, root, V3(2.65, 0.25, 2.65) * s, CFrame.new(0, 0.85 * s, 0), look.Trim)
	gnomeHead(model, root, CFrame.new(0, 1.55 * s, 0), 0.9 * s, look.Hat, false)
	-- Envelope with a belt, a cap and a neck over the burner
	local envelope = airBall(model, root, root, V3(8, 9, 8) * s, CFrame.new(0, 9.2 * s, 0), look.Hull, bag)
	if look.Skull then
		envelope.Transparency = 0.15
		for _, x in { -1.6, 1.6 } do
			airBall(model, root, root, V3(1.9, 2.3, 1) * s, CFrame.new(x * s, 10 * s, -3.45 * s), look.Dark)
		end
		airBall(model, root, root, V3(0.8, 1.2, 0.8) * s, CFrame.new(0, 8.4 * s, -3.9 * s), look.Dark)
		for i = -2, 2 do
			airPart(model, root, root, V3(0.5, 1.2, 0.4) * s, CFrame.new(i * 0.7 * s, 6.5 * s, -3.4 * s), look.Dark)
		end
	else
		airBall(model, root, root, V3(8.2, 2.2, 8.2) * s, CFrame.new(0, 9.2 * s, 0), look.Trim, bag)
		airBall(model, root, root, V3(4.4, 1.6, 4.4) * s, CFrame.new(0, 13.1 * s, 0), look.Trim, bag)
	end
	airTube(model, root, root, V3(0, 4.2, 0) * s, V3(0, 5.4, 0) * s, 2.6 * s, look.Trim)
	for _, x in { -1, 1 } do
		for _, z in { -1, 1 } do
			airBeam(model, root, root, V3(x * 1.15, 0.9, z * 1.15) * s, V3(x * 1.3, 4.4, z * 1.3) * s, 0.09 * s, rgb(60, 50, 40))
		end
	end
	local burner = airPart(model, root, root, V3(0.7, 0.7, 0.7) * s, CFrame.new(0, 2.9 * s, 0), look.Glow, Enum.Material.Neon)
	airLight(burner, look.Glow, 12)
	local flame = Instance.new("Fire")
	flame.Size = (look.Fire or 3) * s
	flame.Heat = 9
	if look.Skull then
		flame.Color = look.Glow
		flame.SecondaryColor = look.Hull
	end
	flame.Parent = burner
	-- The line it fishes your cards out with
	airBeam(model, root, root, V3(0, -0.8, -1.5) * s, V3(0, -5.2, -1.5) * s, 0.1 * s, rgb(60, 50, 40))
	airPart(model, root, root, V3(0.7, 0.6, 0.2) * s, CFrame.new(0, -5.4 * s, -1.5 * s), rgb(200, 205, 215), Enum.Material.Metal)
end

local function buildPlane(model: Model, root: BasePart, s: number, look: AirLook)
	local hullMat = if look.Metal then Enum.Material.Metal else nil
	local wings = look.Wings or 1
	local fat = if look.Twin then 1.25 else 1
	airBall(model, root, root, V3(1.9 * fat, 2 * fat, 8.4) * s, CFrame.new(), look.Hull, hullMat)
	-- Tail
	airPart(model, root, root, V3(4.2, 0.15, 1.3) * s, CFrame.new(0, 0.25 * s, 3.5 * s), look.Hull, hullMat)
	airPart(model, root, root, V3(0.15, 1.7, 1.4) * s, CFrame.new(0, 1.05 * s, 3.6 * s), look.Trim, hullMat)
	gnomeHead(model, root, CFrame.new(0, 1.15 * s * fat, 0.4 * s), 0.75 * s, look.Hat, true)
	if look.Jet then
		-- Swept wings, intakes, a canopy and a lit tailpipe
		for _, side in { -1, 1 } do
			airPart(model, root, root, V3(5.6, 0.2, 2.3) * s, CFrame.new(side * 2.9 * s, -0.2 * s, 0.7 * s) * CFrame.Angles(0, -side * 0.5, 0), look.Hull, hullMat)
			airPart(model, root, root, V3(1.2, 0.22, 2.3) * s, CFrame.new(side * 5 * s, -0.2 * s, 1.9 * s) * CFrame.Angles(0, -side * 0.5, 0), look.Trim, hullMat)
			airPart(model, root, root, V3(0.7, 0.9, 2.6) * s, CFrame.new(side * 1.05 * s, -0.2 * s, -0.6 * s), look.Dark, hullMat)
		end
		local canopy = airBall(model, root, root, V3(1.3, 1.5, 2.8) * s, CFrame.new(0, 1.05 * s, 0.2 * s), look.Glow, Enum.Material.Glass)
		canopy.Transparency = 0.55
		local pipe = airTube(model, root, root, V3(0, 0, 3.6) * s, V3(0, 0, 4.5) * s, 1.1 * s, look.Glow, Enum.Material.Neon)
		airLight(pipe, look.Glow, 12)
		airBall(model, root, root, V3(0.9, 0.9, 2.4) * s, CFrame.new(0, 0, -4.4 * s), look.Dark, hullMat)
	else
		-- Stacked wings with struts between them
		local heights = if wings >= 3 then { -0.75, 0.45, 1.65 } elseif wings == 2 then { -0.7, 1.55 } else { -0.2 }
		local span = if look.Twin then 14 else 11
		for i, y in heights do
			airPart(model, root, root, V3(span + (i - 1) * 0.5, 0.18, 1.9) * s, CFrame.new(0, y * s, (-0.8 - (i - 1) * 0.25) * s), if i % 2 == 1 then look.Hull else look.Trim)
		end
		if #heights > 1 then
			for _, x in { -3.7, 3.7 } do
				for _, z in { -1.4, -0.3 } do
					airBeam(model, root, root, V3(x, heights[1], z) * s, V3(x, heights[#heights], z - 0.3) * s, 0.12 * s, look.Dark)
				end
			end
		end
		if look.Twin then
			for _, x in { -3.4, 3.4 } do
				airTube(model, root, root, V3(x, -0.35, -2.4) * s, V3(x, -0.35, 0.2) * s, 1.1 * s, look.Trim)
				airProp(model, root, V3(x, -0.35, -2.6) * s, Vector3.zAxis, 3 * s, look.Dark, 50)
			end
			local nose = airBall(model, root, root, V3(1.7, 1.7, 1.8) * s, CFrame.new(0, -0.1 * s, -3.7 * s), look.Glow, Enum.Material.Glass)
			nose.Transparency = 0.5
			airBall(model, root, root, V3(0.9, 0.9, 2.4) * s, CFrame.new(0, -1.5 * s, 0), look.Dark, Enum.Material.Metal)
		else
			airTube(model, root, root, V3(0, 0, -4.3) * s, V3(0, 0, -3.4) * s, 1.8 * s, look.Trim)
			airProp(model, root, V3(0, 0, -4.5) * s, Vector3.zAxis, 3.8 * s, look.Dark, 50)
		end
		for _, x in { -0.9, 0.9 } do
			airBeam(model, root, root, V3(x * 0.6, -0.7, -1.4) * s, V3(x, -1.7, -1.5) * s, 0.14 * s, look.Dark)
			airTube(model, root, root, V3(x - 0.15, -1.75, -1.5) * s, V3(x + 0.15, -1.75, -1.5) * s, 0.9 * s, rgb(24, 24, 24))
		end
	end
	airMuzzle(root, if look.Twin then V3(0, -1.9, 0) * s else V3(0, -0.3, -4.9) * s)
end

local function buildAirship(model: Model, root: BasePart, s: number, look: AirLook)
	local hullMat = if look.Metal then Enum.Material.Metal else Enum.Material.Fabric
	local trimMat = if look.Neon then Enum.Material.Neon else hullMat
	airBall(model, root, root, V3(8, 8, 26) * s, CFrame.new(), look.Hull, hullMat)
	airBall(model, root, root, V3(5.2, 5.2, 6) * s, CFrame.new(0, 0, -10.5 * s), look.Trim, trimMat)
	for _, z in { -5, 0, 5 } do
		airBall(model, root, root, V3(8.15, 8.15, 1.1) * s * (if z == 0 then 1 else 0.94), CFrame.new(0, 0, z * s), look.Trim, trimMat)
	end
	-- Tail fins
	for _, y in { -1, 1 } do
		airPart(model, root, root, V3(0.3, 4.2, 4.2) * s, CFrame.new(0, y * 3.6 * s, 10.6 * s), look.Trim, trimMat)
		airPart(model, root, root, V3(4.2, 0.3, 4.2) * s, CFrame.new(y * 3.6 * s, 0, 10.6 * s), look.Trim, trimMat)
	end
	-- Gondola slung underneath, lit from inside
	airPart(model, root, root, V3(2.8, 2, 10) * s, CFrame.new(0, -4.9 * s, -0.5 * s), look.Dark, if look.Metal then Enum.Material.Metal else Enum.Material.WoodPlanks)
	local windows = airPart(model, root, root, V3(2.9, 0.55, 8.6) * s, CFrame.new(0, -4.6 * s, -0.5 * s), look.Glow, Enum.Material.Neon)
	airLight(windows, look.Glow, 16)
	for _, z in { -4, 3 } do
		for _, x in { -1.2, 1.2 } do
			airBeam(model, root, root, V3(x, -3.9, z) * s, V3(x * 1.6, -3, z) * s, 0.14 * s, look.Dark)
		end
	end
	-- Engines either side, and guns out of the gondola
	for _, x in { -1, 1 } do
		airBeam(model, root, root, V3(x * 1.4, -4.6, 3) * s, V3(x * 3.3, -3.9, 3) * s, 0.2 * s, look.Dark)
		airTube(model, root, root, V3(x * 3.5, -3.8, 2.2) * s, V3(x * 3.5, -3.8, 4) * s, 1.1 * s, look.Dark, Enum.Material.Metal)
		airProp(model, root, V3(x * 3.5, -3.8, 4.25) * s, Vector3.zAxis, 3 * s, look.Trim, 34)
		for _, z in { -3.4, -1.2 } do
			airTube(model, root, root, V3(x * 1.3, -5.2, z) * s, V3(x * 3, -6.1, z) * s, 0.4 * s, rgb(20, 20, 24), Enum.Material.Metal)
		end
	end
	gnomeHead(model, root, CFrame.new(0, -3.5 * s, -5.2 * s), 0.8 * s, look.Hat, false)
	if look.Metal then
		-- Dreadnoughts carry a turret on the roof and a ram on the nose
		airPart(model, root, root, V3(2.4, 1, 3) * s, CFrame.new(0, 4.2 * s, -2 * s), look.Dark, Enum.Material.Metal)
		airTube(model, root, root, V3(0, 4.4, -3.2) * s, V3(0, 4.6, -6) * s, 0.4 * s, rgb(20, 20, 24), Enum.Material.Metal)
		airBall(model, root, root, V3(1.6, 1.6, 5) * s, CFrame.new(0, 0, -13.4 * s), look.Trim, Enum.Material.Metal)
	end
	if look.Fire then
		local fire = Instance.new("Fire")
		fire.Size = look.Fire * s
		fire.Heat = 4
		fire.Parent = windows
	end
	airMuzzle(root, V3(0, -6.2, -0.5) * s)
end

local function buildCarrier(model: Model, root: BasePart, s: number, look: AirLook)
	local metal = Enum.Material.Metal
	-- Hull, keel and a flight deck wider than both
	airPart(model, root, root, V3(16, 4, 38) * s, CFrame.new(0, -0.4 * s, 0), look.Hull, metal)
	airPart(model, root, root, V3(10, 2.6, 30) * s, CFrame.new(0, -3.6 * s, 0), look.Trim, metal)
	airPart(model, root, root, V3(12, 3, 6) * s, CFrame.new(0, -0.9 * s, -20.5 * s) * CFrame.Angles(math.rad(22), 0, 0), look.Hull, metal)
	airPart(model, root, root, V3(21, 0.9, 44) * s, CFrame.new(0, 2 * s, -1 * s), look.Dark, metal)
	airPart(model, root, root, V3(0.5, 0.1, 40) * s, CFrame.new(-3 * s, 2.5 * s, -1 * s), look.Glow, Enum.Material.Neon)
	for z = -18, 16, 4 do
		airPart(model, root, root, V3(0.35, 0.1, 1.6) * s, CFrame.new(1.5 * s, 2.5 * s, z * s), rgb(235, 235, 235), Enum.Material.Neon)
		for _, x in { -9.8, 9.8 } do
			airPart(model, root, root, V3(0.3, 0.3, 0.3) * s, CFrame.new(x * s, 2.6 * s, z * s), rgb(255, 60, 40), Enum.Material.Neon)
		end
	end
	-- The island: bridge, lit windows, a radar that turns
	airPart(model, root, root, V3(4, 5.6, 9) * s, CFrame.new(8 * s, 5.2 * s, 5 * s), look.Trim, metal)
	local bridge = airPart(model, root, root, V3(4.2, 0.8, 9.2) * s, CFrame.new(8 * s, 6.6 * s, 5 * s), look.Glow, Enum.Material.Neon)
	airLight(bridge, look.Glow, 26)
	airPart(model, root, root, V3(3, 1.4, 5) * s, CFrame.new(8 * s, 8.7 * s, 5 * s), look.Hull, metal)
	local radar = airPart(model, root, root, V3(3.4, 1.1, 0.25) * s, CFrame.new(8 * s, 10 * s, 5 * s), look.Dark, metal)
	airJoint("Spin", root, radar, CFrame.new(V3(8, 10, 5) * s), { Axis = Vector3.yAxis, Rate = 1.6 })
	gnomeHead(model, root, CFrame.new(8 * s, 8.9 * s, 1.6 * s), 1.1 * s, look.Hat, false)
	-- Hangar mouth glowing at the stern
	airPart(model, root, root, V3(11, 2.6, 0.3) * s, CFrame.new(0, -0.2 * s, 19.05 * s), look.Glow, Enum.Material.Neon)
	-- Four lift fans on outriggers
	for _, x in { -1, 1 } do
		for _, z in { -1, 1 } do
			local at = V3(x * 14.5, 0.2, z * 13 - 1) * s
			airPart(model, root, root, V3(6.5, 1.2, 3.4) * s, CFrame.new(x * 9.6 * s, 0.2 * s, (z * 13 - 1) * s), look.Trim, metal)
			local ring = airTube(model, root, root, at - V3(0, 0.9, 0) * s, at + V3(0, 0.9, 0) * s, 9.4 * s, look.Dark, metal)
			ring.Transparency = 0
			local wash = airTube(model, root, root, at - V3(0, 1.05, 0) * s, at - V3(0, 0.9, 0) * s, 8 * s, rgb(120, 220, 255), Enum.Material.Neon)
			wash.Transparency = 0.25
			airProp(model, root, at + V3(0, 1.05, 0) * s, Vector3.yAxis, 8.6 * s, look.Hull, 30, 3)
		end
	end
	-- Belly turrets
	for _, z in { -10, 0, 10 } do
		airBall(model, root, root, V3(2.6, 2.6, 2.6) * s, CFrame.new(0, -5 * s, z * s), look.Dark, metal)
		for _, x in { -0.5, 0.5 } do
			airTube(model, root, root, V3(x, -5.4, z) * s, V3(x, -6.8, z - 1.8) * s, 0.4 * s, rgb(20, 20, 24), metal)
		end
	end
	-- A couple of jets chained down on deck
	for i, z in { -13, -6 } do
		local at = CFrame.new((if i == 1 then 4 else 5.5) * s, 3 * s, z * s) * CFrame.Angles(0, math.rad(-25), 0)
		airBall(model, root, root, V3(0.9, 0.9, 4.2) * s, at, rgb(120, 130, 146), metal)
		airPart(model, root, root, V3(4.6, 0.12, 1.3) * s, at * CFrame.new(0, 0, 0.5 * s), rgb(120, 130, 146), metal)
		airPart(model, root, root, V3(0.1, 0.9, 0.8) * s, at * CFrame.new(0, 0.5 * s, 1.7 * s), look.Glow, metal)
	end
	airMuzzle(root, V3(0, -6.6, 0) * s)
end

local function buildDragon(model: Model, root: BasePart, s: number, look: AirLook)
	local trimMat = if look.Neon then Enum.Material.Neon else nil
	airBall(model, root, root, V3(3, 2.8, 7.4) * s, CFrame.new(), look.Hull)
	airBall(model, root, root, V3(2.3, 2, 6.2) * s, CFrame.new(0, -0.6 * s, 0), look.Trim, trimMat)
	-- Neck and head
	airBall(model, root, root, V3(1.9, 1.9, 3) * s, CFrame.new(0, 0.5 * s, -3.9 * s) * CFrame.Angles(math.rad(18), 0, 0), look.Hull)
	airBall(model, root, root, V3(1.5, 1.5, 2.8) * s, CFrame.new(0, 1.1 * s, -5.7 * s) * CFrame.Angles(math.rad(14), 0, 0), look.Hull)
	local head = airBall(model, root, root, V3(1.8, 1.6, 2.8) * s, CFrame.new(0, 1.5 * s, -7.5 * s), look.Hull)
	airBall(model, root, root, V3(1.3, 0.9, 1.9) * s, CFrame.new(0, 1.3 * s, -8.9 * s), look.Hull)
	airBall(model, root, root, V3(1.1, 0.5, 1.8) * s, CFrame.new(0, 0.75 * s, -8.6 * s) * CFrame.Angles(math.rad(-14), 0, 0), look.Dark)
	for _, x in { -1, 1 } do
		airBall(model, root, root, V3(0.35, 0.4, 0.5) * s, CFrame.new(x * 0.62 * s, 1.95 * s, -7.9 * s), look.Glow, Enum.Material.Neon)
		airBeam(model, root, root, V3(x * 0.55, 2.1, -6.9) * s, V3(x * 0.95, 3.1, -5.4) * s, 0.32 * s, look.Hat)
		if look.Crown then
			airBeam(model, root, root, V3(x * 0.8, 1.7, -6.8) * s, V3(x * 1.8, 2.2, -5.2) * s, 0.26 * s, look.Hat)
		end
		-- Legs tucked up under the belly
		for _, z in { -1.9, 1.9 } do
			airBall(model, root, root, V3(0.9, 1.5, 1.2) * s, CFrame.new(x * 1.15 * s, -1.3 * s, z * s) * CFrame.Angles(math.rad(30), 0, 0), look.Hull)
		end
	end
	airLight(head, look.Glow, 10 + 4 * s)
	-- Spines down the back, and a tail that tapers to a blade
	for i = 0, 5 do
		airPart(model, root, root, V3(0.2, 0.8, 0.7) * s, CFrame.new(0, 1.5 * s, (-2.5 + i) * s) * CFrame.Angles(math.rad(25), 0, 0), look.Trim, trimMat)
	end
	local tail = { { 4.4, 1.9 }, { 6.5, 1.4 }, { 8.3, 1 }, { 9.9, 0.65 } }
	for _, seg in tail do
		airBall(model, root, root, V3(seg[2], seg[2], 2.6) * s, CFrame.new(0, 0, seg[1] * s), look.Hull)
	end
	airPart(model, root, root, V3(1.7, 0.15, 1.4) * s, CFrame.new(0, 0, 11.2 * s) * CFrame.Angles(0, math.rad(45), 0), look.Trim, trimMat)
	-- Wings: a leading bone each, with the membrane hung behind it
	for _, side in { -1, 1 } do
		local shoulder = V3(side * 1.1, 1, -1.2) * s
		local elbow = V3(side * 5.2, 1.6, -1.8) * s
		local tip = V3(side * 9.4, 1.1, 0.4) * s
		local bone = airBeam(model, root, root, shoulder, elbow, 0.34 * s, look.Dark)
		airBeam(model, bone, root, elbow, tip, 0.26 * s, look.Dark)
		local inner = airPart(model, bone, root, V3(4.2, 0.1, 4.6) * s, CFrame.new(side * 3.1 * s, 1.25 * s, 0.6 * s) * CFrame.Angles(0, 0, side * 0.14), look.Dark)
		local outer = airPart(model, bone, root, V3(4.4, 0.1, 3.6) * s, CFrame.new(side * 7.2 * s, 1.3 * s, 1.5 * s) * CFrame.Angles(0, side * -0.3, side * -0.1), look.Dark)
		inner.Transparency = 0.12
		outer.Transparency = 0.12
		for _, x in { 3, 5.2, 7.4 } do
			airBeam(model, bone, root, V3(side * x, 1.35, -1.4) * s, V3(side * (x + 0.5), 1.3, 3) * s, 0.14 * s, look.Trim, trimMat)
		end
		airJoint("Flap", root, bone, CFrame.new(shoulder), { Side = side, Amp = 0.55, Rate = 6.5 / math.sqrt(s) })
	end
	-- The fire it breathes on the way past
	local mouth = Instance.new("Attachment")
	mouth.Name = "Muzzle"
	mouth.CFrame = CFrame.new(V3(0, 1, -9.8) * s) * CFrame.Angles(math.rad(-24), 0, 0)
	mouth.Parent = root
	local breath = Instance.new("ParticleEmitter")
	breath.Name = "Breath"
	breath.Enabled = false
	breath.Texture = "rbxasset://textures/particles/fire_main.dds"
	breath.Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, rgb(255, 245, 190)), ColorSequenceKeypoint.new(0.35, look.Trim), ColorSequenceKeypoint.new(1, rgb(90, 20, 10)) })
	breath.LightEmission = 0.85
	breath.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2 * s), NumberSequenceKeypoint.new(1, 6 * s) })
	breath.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(0.7, 0.4), NumberSequenceKeypoint.new(1, 1) })
	breath.Lifetime = NumberRange.new(0.45, 0.7)
	breath.Rate = 90
	breath.Rotation = NumberRange.new(0, 360)
	breath.RotSpeed = NumberRange.new(-120, 120)
	breath.EmissionDirection = Enum.NormalId.Front
	breath.Parent = mouth
	if look.Fire then
		local fire = Instance.new("Fire")
		fire.Size = look.Fire * s * 0.5
		fire.Heat = 6
		fire.Parent = head
	end
end

local AIR_BUILDERS: { [string]: { Size: Vector3, Build: (Model, BasePart, number, AirLook) -> () } } = {
	Copter = { Size = V3(2.6, 2.4, 4), Build = buildCopter },
	Balloon = { Size = V3(2.4, 2, 2.4), Build = buildBalloon },
	Plane = { Size = V3(2, 2, 7), Build = buildPlane },
	Airship = { Size = V3(6, 6, 18), Build = buildAirship },
	Carrier = { Size = V3(14, 4, 34), Build = buildCarrier },
	Dragon = { Size = V3(2.6, 2.4, 6), Build = buildDragon },
}

local function buildFlyer(kind: Config.GnomeKind, at: Vector3, facing: Vector3): (Model, BasePart)
	local base = Config.GnomeBase(kind)
	local builder = AIR_BUILDERS[base] or AIR_BUILDERS.Copter
	local look = AIR_LOOKS[kind.Id] or AIR_LOOKS.Gyro
	local s = kind.Scale
	local model = Instance.new("Model")
	model.Name = kind.Name
	local pos = Vector3.new(at.X, GROUND_Y + (kind.Flies or 14), at.Z)
	local dir = flat(facing)
	local root = airRoot(model, builder.Size * s, CFrame.lookAt(pos, pos + (if dir.Magnitude > 0.1 then dir else -Vector3.zAxis)))
	builder.Build(model, root, s, look)
	if look.Crown and base ~= "Dragon" then
		-- An ace flies a streamer from each wingtip
		for _, x in { -5.6, 5.6 } do
			airPart(model, root, root, V3(0.12, 0.5, 4) * s, CFrame.new(x * s, -0.7 * s, 2.4 * s), GOLD, Enum.Material.Neon)
		end
	end
	if kind.Tint then
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") and d ~= root and d.Material ~= Enum.Material.Neon and d.Material ~= Enum.Material.Glass then
				d.Color = d.Color:Lerp(kind.Tint, 0.78)
				if kind.TintMaterial then
					d.Material = kind.TintMaterial
				end
			end
		end
		if kind.Sparkle then
			local sparkles = Instance.new("Sparkles")
			sparkles.SparkleColor = kind.Tint
			sparkles.Parent = root
		end
	end
	model:SetAttribute("Gnome", base)
	model:SetAttribute("GnomeKind", kind.Id)
	model:SetAttribute("Action", "")
	CollectionService:AddTag(model, "Gnome")
	return model, root
end

local function healthBar(root: BasePart, kind: Config.GnomeKind): (Frame, TextLabel)
	local air = if kind.Flies then AIR_SIZE[Config.GnomeBase(kind)] else nil
	local big = Config.GnomeBase(kind) == "Tank" or (air ~= nil and air.Radius >= 8)
	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.fromOffset(if kind.Boss then 260 elseif big then 110 else 60, 22)
	billboard.StudsOffset = Vector3.new(0, if air then air.Top * kind.Scale elseif big then 7 * kind.Scale else 3.6 * kind.Scale, 0)
	billboard.MaxDistance = if kind.Boss then 400 else 150
	billboard.AlwaysOnTop = true
	billboard.Adornee = root
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, 0, 0, 12)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.TextColor3 = Color3.fromRGB(255, 80, 80)
	label.TextStrokeTransparency = 0.3
	label.Text = if kind.Boss then string.upper(kind.Name) else ""
	label.Parent = billboard
	local back = Instance.new("Frame")
	back.Position = UDim2.fromOffset(0, 14)
	back.Size = UDim2.new(1, 0, 0, 6)
	back.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
	back.BorderSizePixel = 0
	back.Parent = billboard
	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = Color3.fromRGB(255, 70, 70)
	fill.BorderSizePixel = 0
	fill.Parent = back
	billboard.Parent = root
	return fill, label
end

-- ── Movement ─────────────────────────────────────────────────────────────

local function moveTo(g: Gnome, goal: Vector3)
	local fly = g.Fly
	if fly then
		fly.Goal = goal + (if g.Fleeing then Vector3.zero else fly.Offset)
		fly.Face = nil
		return
	elseif g.Clip then
		g.Humanoid:MoveTo(goal) -- nothing is in its way
		return
	end
	local now = os.clock()
	local stale = g.Path == nil
		or g.PathGoal == nil
		or flatDist(g.PathGoal :: Vector3, goal) > 6
		or now - g.PathTime > 3
		or g.PathIndex > #(g.Path :: { Vector3 })
	if stale and not g.Computing then
		g.Computing = true
		local from = g.Root.Position
		task.spawn(function()
			local path = PathfindingService:CreatePath(g.Agent)
			local ok = pcall(function()
				path:ComputeAsync(from, goal)
			end)
			local points = {}
			if ok and path.Status == Enum.PathStatus.Success then
				for i, wp in path:GetWaypoints() do
					if i > 1 then
						table.insert(points, wp.Position)
					end
				end
			end
			if #points == 0 then
				points = { goal }
			end
			g.Path = points
			g.PathIndex = 1
			g.PathGoal = goal
			g.PathTime = os.clock()
			g.Computing = false
		end)
	end
	local path = g.Path
	if not path then
		g.Humanoid:MoveTo(goal)
		return
	end
	local pos = g.Root.Position
	local reach = if Config.GnomeBase(g.Kind) == "Tank" then 5 else 2.5 * g.Kind.Scale
	while g.PathIndex <= #path and flatDist(pos, path[g.PathIndex]) < reach do
		g.PathIndex += 1
	end
	g.Humanoid:MoveTo(path[g.PathIndex] or goal)
end

local function stop(g: Gnome)
	local fly = g.Fly
	if fly then
		fly.Goal = g.Root.Position
		return
	end
	g.Humanoid:MoveTo(g.Root.Position)
end

local function face(g: Gnome, target: Vector3)
	local fly = g.Fly
	if fly then
		fly.Face = target
		return
	end
	local pos = g.Root.Position
	local look = flat(target - pos)
	if look.Magnitude > 0.1 then
		g.Root.CFrame = CFrame.lookAt(pos, pos + look)
	end
end

-- ── Flying ───────────────────────────────────────────────────────────────

local function setBreath(g: Gnome, on: boolean)
	local fly = g.Fly
	if fly and fly.Breath and fly.Breath.Enabled ~= on then
		fly.Breath.Enabled = on
	end
end

-- Hangs a freshly built flyer from its constraints
local function takeOff(g: Gnome, raid: Raid)
	local kind, root = g.Kind, g.Root
	local base = Config.GnomeBase(kind)
	local plane = base == "Plane" or base == "Dragon"
	local heavy = base == "Airship" or base == "Carrier"
	local at = Instance.new("Attachment")
	at.Name = "FlyAt"
	at.Parent = root
	local mover = Instance.new("LinearVelocity")
	mover.Attachment0 = at
	mover.RelativeTo = Enum.ActuatorRelativeTo.World
	mover.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	mover.MaxForce = math.huge
	mover.VectorVelocity = Vector3.zero
	mover.Parent = root
	local gyro = Instance.new("AlignOrientation")
	gyro.Mode = Enum.OrientationAlignmentMode.OneAttachment
	gyro.Attachment0 = at
	gyro.MaxTorque = math.huge
	gyro.Responsiveness = if heavy then 4 elseif plane then 18 else 10
	gyro.CFrame = root.CFrame.Rotation
	gyro.Parent = root
	local heading = flat(root.CFrame.LookVector)
	local breath = root:FindFirstChild("Breath", true)
	g.Fly = {
		Plane = plane,
		Alt = (kind.Flies or 14) + (if heavy then 0 else raid.Rng:NextNumber(-1.5, 1.5)),
		Goal = root.Position + heading * 40,
		Offset = if plane or kind.Steals > 0
			then Vector3.zero
			else CFrame.Angles(0, raid.Rng:NextNumber(0, math.pi * 2), 0):VectorToWorldSpace(Vector3.xAxis) * bodyRadius(kind) * raid.Rng:NextNumber(0.8, 2.6),
		Face = nil,
		Heading = if heading.Magnitude > 0.1 then heading.Unit else -Vector3.zAxis,
		Vel = Vector3.zero,
		Bank = 0,
		Turn = kind.Speed / (if base == "Dragon" then 15 else 20), -- rad/s: the turning circle is 15-20 studs
		Accel = if heavy then 0.8 else 2.5,
		Tilt = if base == "Copter" then 0.28 else 0,
		Bob = if heavy then 0.25 elseif plane then 0.4 else 0.7,
		Seed = raid.Rng:NextNumber(0, 100),
		Mover = mover,
		Gyro = gyro,
		Phase = "In",
		PhaseUntil = os.clock() + 20,
		Turret = nil,
		Slot = nil,
		Picked = false,
		Breath = if breath and breath:IsA("ParticleEmitter") then breath else nil,
	}
end

-- Every frame: steer toward the goal. Planes and dragons never stop and can
-- only turn so fast; everything else drifts over and holds station.
local function flyLoop(raid: Raid, g: Gnome)
	local fly = g.Fly :: Fly
	local root = g.Root
	while g.Alive and raid.Running and g.Model.Parent do
		local dt = RunService.Heartbeat:Wait()
		if not g.Alive or not g.Model.Parent then
			break
		end
		local now = os.clock()
		local pos = root.Position
		local speed = g.Kind.Speed
			* (if g.Fleeing and #g.Carrying > 0 then 0.85 else 1)
			* (if now < g.ChillUntil then g.ChillFactor else 1)
		local alt = GROUND_Y + fly.Alt + math.sin(now * 1.3 + fly.Seed) * fly.Bob
		local climb = math.clamp((alt - pos.Y) * 2, -14, 14)
		local to = flat(fly.Goal - pos)
		if fly.Plane then
			local want = if to.Magnitude > 1 then to.Unit else fly.Heading
			local angle = math.acos(math.clamp(fly.Heading:Dot(want), -1, 1))
			local sign = if fly.Heading:Cross(want).Y >= 0 then 1 else -1
			local step = math.min(angle, fly.Turn * dt)
			fly.Heading = flat(CFrame.Angles(0, sign * step, 0):VectorToWorldSpace(fly.Heading)).Unit
			fly.Bank += (sign * math.min(angle * 1.5, 0.8) - fly.Bank) * math.min(dt * 4, 1)
			fly.Vel = fly.Heading * speed
			fly.Mover.VectorVelocity = fly.Vel + Vector3.new(0, climb, 0)
			fly.Gyro.CFrame = CFrame.lookAt(Vector3.zero, fly.Heading) * CFrame.Angles(climb * 0.012, 0, fly.Bank)
		else
			local dist = to.Magnitude
			local want = if dist > 0.3 then to.Unit * math.min(speed, dist * 1.8) else Vector3.zero
			fly.Vel = fly.Vel:Lerp(want, math.min(dt * fly.Accel, 1))
			local look = if fly.Face then flat(fly.Face - pos) elseif fly.Vel.Magnitude > 1.5 then fly.Vel else Vector3.zero
			if look.Magnitude > 0.5 then
				fly.Heading = look.Unit
			end
			local lean = math.clamp(fly.Vel:Dot(fly.Heading) / math.max(g.Kind.Speed, 1), -1, 1)
			local sway = math.sin(now * 0.9 + fly.Seed) * 0.03
			fly.Mover.VectorVelocity = fly.Vel + Vector3.new(0, climb, 0)
			fly.Gyro.CFrame = CFrame.lookAt(Vector3.zero, fly.Heading) * CFrame.Angles(-lean * fly.Tilt + sway, 0, sway)
		end
	end
end

-- Shot down: it goes in burning, and the wreck lands on whatever is underneath
local function crash(raid: Raid, g: Gnome)
	local fly = g.Fly :: Fly
	local model, root = g.Model, g.Root
	local base = Config.GnomeBase(g.Kind)
	local big = base == "Airship" or base == "Carrier" or g.Kind.Boss == true
	local radius = bodyRadius(g.Kind)
	model:SetAttribute("Gnome", nil) -- nothing left to aim at
	setBreath(g, false)
	local bar = g.Bar:FindFirstAncestorOfClass("BillboardGui")
	if bar then
		bar:Destroy()
	end
	local sink = if big then 8 else 24
	local forward = fly.Heading * (if fly.Plane then g.Kind.Speed * 0.7 else fly.Vel.Magnitude * 0.5)
	fly.Mover.VectorVelocity = forward + Vector3.new(0, -sink, 0)
	fly.Gyro.Responsiveness = if big then 1.5 else 5
	fly.Gyro.CFrame = CFrame.lookAt(Vector3.zero, fly.Heading) * CFrame.Angles(if big then -0.3 else -0.95, 0, raid.Rng:NextNumber(-0.9, 0.9) * (if big then 0.4 else 1))
	local fire = Instance.new("Fire")
	fire.Size = math.clamp(radius * 2.5, 5, 30)
	fire.Heat = 18
	fire.Parent = root
	local smoke = Instance.new("Smoke")
	smoke.Size = math.clamp(radius * 1.5, 3, 25)
	smoke.Color = rgb(40, 40, 40)
	smoke.Opacity = 0.5
	smoke.RiseVelocity = 8
	smoke.Parent = root
	local time = math.max((root.Position.Y - GROUND_Y - math.min(radius * 0.3, 3)) / sink, 0.25)
	if big then
		-- It cooks off all the way down
		for i = 1, math.floor(time / 0.4) do
			task.delay(i * 0.4, function()
				if model.Parent and raid.Running then
					local off = Vector3.new(raid.Rng:NextNumber(-1, 1), raid.Rng:NextNumber(-0.3, 0.3), raid.Rng:NextNumber(-1, 1)) * radius * 0.7
					raid.Hooks.Fx("Boom", root.Position + off, radius * 0.45)
				end
			end)
		end
	end
	task.delay(time, function()
		if not model.Parent then
			return
		end
		local at = Vector3.new(root.Position.X, GROUND_Y, root.Position.Z)
		model:Destroy()
		if raid.Running then
			raid.Hooks.Fx("Boom", at, radius * 1.5 + 4)
			GnomeService.DamageArea(raid, at, radius + 3, g.MaxHealth * 0.25)
		end
	end)
end

-- ── GPUs ─────────────────────────────────────────────────────────────────

local function gpuName(id: string): string
	local gpu = Config.GetGpu(id)
	return if gpu then gpu.Name else "GPU"
end

local function attachCarry(g: Gnome, gpuId: string)
	local gpu = Config.GetGpu(gpuId)
	local s = g.Kind.Scale
	local index = #g.CarryParts / 2
	local offset = CFrame.new(0, (0.5 + index * 0.4) * s, 1.45 * s) * CFrame.Angles(math.rad(-20), 0, 0)
	if g.Fly then
		offset = CFrame.new(0, -(5.9 + index * 0.45) * s, -1.5 * s) -- swinging on the hook
	end
	local p = part(g.Model, g.Root, Vector3.new(1.3, 0.35, 1) * s, offset, Color3.fromRGB(38, 40, 46))
	local strip = part(g.Model, g.Root, Vector3.new(1.1, 0.12, 0.05) * s, offset * CFrame.new(0, 0.1 * s, 0.52 * s), if gpu then gpu.Color else Color3.new(1, 1, 1))
	strip.Material = Enum.Material.Neon
	table.insert(g.CarryParts, p)
	table.insert(g.CarryParts, strip)
end

-- Hand stolen cards back. A recovered card is dropped back on its rails,
-- sticking out of its bay: you still have to push it in. If the bay has been
-- refilled it goes to the delivery pallet instead (or is refunded).
local function returnGpus(raid: Raid, g: Gnome, live: boolean)
	local racks = raid.Hooks.GetRacks()
	for _, item in g.Carrying do
		local rack = racks[item.Slot]
		if rack and rack.Built and not rack.Bays[item.Bay] then
			rack.Bays[item.Bay] = { Id = item.Gpu, Seated = not live }
			if live then
				raid.Hooks.RacksChanged(item.Slot)
				raid.Hooks.Notify(`Recovered your {gpuName(item.Gpu)}! Push it back in.`, "good")
			end
		elseif raid.Hooks.StorePart(item.Gpu) then
			if live then
				raid.Hooks.Notify(`Recovered your {gpuName(item.Gpu)}! It's on the delivery pallet.`, "good")
			end
		else
			local gpu = Config.GetGpu(item.Gpu)
			if gpu then
				raid.Hooks.AddCash(gpu.Cost)
			end
		end
	end
	table.clear(g.Carrying)
end

local function hasGpu(rack: Config.Rack): boolean
	for _, bay in Config.Bays do
		if bay.Kind == "Gpu" and rack.Bays[bay.Id] then
			return true
		end
	end
	return false
end

-- The bay holding the rack's most valuable card
local function bestGpuBay(rack: Config.Rack): string?
	local best, bestTier = nil, -1
	for _, bay in Config.Bays do
		local state = rack.Bays[bay.Id]
		local gpu = if bay.Kind == "Gpu" and state then Config.GetGpu(state.Id) else nil
		if gpu and gpu.Tier > bestTier then
			best, bestTier = bay.Id, gpu.Tier
		end
	end
	return best
end

-- ── Lifecycle ────────────────────────────────────────────────────────────

-- ── Grabbing ─────────────────────────────────────────────────────────────

local function grabbedCount(raid: Raid, humanoid: Humanoid): number
	local n = 0
	for _, g in raid.Gnomes do
		if g.Latch and g.Latch.Humanoid == humanoid then
			n += 1
		end
	end
	return n
end

local function setGrabbed(humanoid: Humanoid, n: number)
	local player = humanoid.Parent and Players:GetPlayerFromCharacter(humanoid.Parent)
	if player then
		player:SetAttribute("Grabbed", n)
	end
end

-- Each grabbed player is slowed by the gnomes on their own back
local function applyGrab(raid: Raid)
	local counts: { [Humanoid]: number } = {}
	for _, g in raid.Gnomes do
		if g.Latch then
			counts[g.Latch.Humanoid] = (counts[g.Latch.Humanoid] or 0) + 1
		end
	end
	for humanoid, base in raid.Slowed do
		if not counts[humanoid] then
			raid.Slowed[humanoid] = nil
			if humanoid.Parent then
				humanoid.WalkSpeed = base
			end
			setGrabbed(humanoid, 0)
		end
	end
	for humanoid, n in counts do
		local base = raid.Slowed[humanoid] or humanoid.WalkSpeed
		raid.Slowed[humanoid] = base
		humanoid.WalkSpeed = base * Config.Grab.Slow ^ math.min(n, 2)
		setGrabbed(humanoid, n)
	end
end

local function setGroup(g: Gnome, group: string)
	for _, d in g.Model:GetDescendants() do
		if d:IsA("BasePart") then
			d.CollisionGroup = group
		end
	end
end

local function unlatch(raid: Raid, g: Gnome, thrown: boolean)
	local latch = g.Latch
	if not latch then
		return
	end
	g.Latch = nil
	for _, c in latch.Conns do
		c:Disconnect()
	end
	applyGrab(raid)
	if not g.Model.Parent then
		return
	end
	g.Model:SetAttribute("Action", "")
	setGroup(g, "Gnomes")
	if thrown then
		-- Flung off backwards, and it lies there seeing stars
		local cf = g.Root.CFrame
		local back = flat(-cf.LookVector)
		local at = cf.Position + (if back.Magnitude > 0.1 then back.Unit else Vector3.xAxis) * 7
		g.Root.CFrame = CFrame.new(at.X, cf.Position.Y + 1, at.Z)
		g.StunUntil = os.clock() + Config.Grab.Stun
		g.Label.Text = "DAZED"
		raid.Hooks.Fx("Boom", g.Root.Position, 2)
	end
	g.Root.Anchored = false
	pcall(function()
		g.Root:SetNetworkOwner(nil)
	end)
end

local function latch(raid: Raid, g: Gnome, root: BasePart)
	local humanoid = (root.Parent :: Instance):FindFirstChildOfClass("Humanoid")
	if g.Latch or not humanoid then
		return
	end
	local slot = grabbedCount(raid, humanoid)
	local record = { Conns = {} :: { RBXScriptConnection }, Jumps = 0, Humanoid = humanoid, Root = root }
	g.Latch = record
	g.Path = nil
	g.Root.Anchored = true
	setGroup(g, "GnomeLatched")
	g.Model:SetAttribute("Action", "Steal") -- both hands scrabbling
	g.Label.Text = "JUMP!"
	-- Hangs off your back; the next ones take a shoulder each
	local side = if slot == 0 then 0 elseif slot % 2 == 1 then -0.9 else 0.9
	local offset = CFrame.new(side, 0.4 + (slot // 3) * 0.8, 1.1) * CFrame.Angles(math.rad(-12), 0, 0)
	table.insert(record.Conns, RunService.Heartbeat:Connect(function()
		if root.Parent and g.Alive then
			g.Root.CFrame = root.CFrame * offset
		end
	end))
	table.insert(record.Conns, humanoid.StateChanged:Connect(function(_, new)
		if new == Enum.HumanoidStateType.Jumping and g.Latch == record then
			record.Jumps += 1
			if record.Jumps >= Config.Grab.Jumps then
				unlatch(raid, g, true)
			end
		end
	end))
	applyGrab(raid)
	raid.Hooks.Notify(`A {g.Kind.Name} is on your back! JUMP to shake it off!`, "alert", Players:GetPlayerFromCharacter(humanoid.Parent :: any))
end

local function setBoss(raid: Raid, g: Gnome?)
	raid.Boss = g
	local set = raid.Hooks.Set
	set("BossName", if g then g.Kind.Name else "")
	set("BossHealth", if g then math.clamp(g.Health / g.MaxHealth, 0, 1) else 0)
end

local function remove(raid: Raid, g: Gnome, keepModel: boolean?)
	if not g.Alive then
		return
	end
	unlatch(raid, g, false)
	if raid.Boss == g then
		setBoss(raid, nil)
	end
	g.Alive = false
	raid.Gnomes[g.Model] = nil
	raid.Count -= 1
	if not keepModel then
		g.Model:Destroy()
	end
	raid.Hooks.Set("GnomesLeft", raid.Count + raid.Spawning)
end

-- Kinds that die with a shriek instead of a squeak
local DEMONS: { [string]: boolean } = {
	Imp = true, Grasper = true, Cultist = true, Fiend = true, Archdemon = true,
	Lantern = true, Drake = true, Wyrm = true, Ark = true,
}

local function kill(raid: Raid, g: Gnome)
	if not g.Alive then
		return
	end
	raid.Hooks.Fx(
		"Poof",
		g.Root.Position,
		g.Bounty,
		bodyRadius(g.Kind) >= 5 or g.Kind.Boss == true,
		if g.Kind.Boss then "Boss" elseif DEMONS[g.Kind.Id] then "Demon" else nil
	)
	raid.Hooks.AddCash(math.floor(g.Bounty * raid.BountyScale))
	raid.Hooks.Killed(g.Kind.Boss == true)
	if g.Kind.Boss then
		raid.Hooks.Fx("Boom", g.Root.Position, 10 * g.Kind.Scale)
		raid.Hooks.Notify(`{g.Kind.Name} HAS FALLEN!  +{Format.Money(g.Bounty)}`, "good")
	end
	returnGpus(raid, g, true)
	if g.Fly then
		remove(raid, g, true)
		crash(raid, g)
	else
		remove(raid, g)
	end
end

local function startFlee(raid: Raid, g: Gnome)
	if g.Fleeing then
		return
	end
	g.Fleeing = true
	g.Label.Text = if #g.Carrying > 0 then "ESCAPING!" else ""
	g.Model:SetAttribute("Action", if #g.Carrying > 0 then "Carry" else "")
	local c = center(raid)
	local dir = flat(g.Root.Position - c)
	if dir.Magnitude < 1 then
		local a = raid.Rng:NextNumber(0, math.pi * 2)
		dir = Vector3.new(math.cos(a), 0, math.sin(a))
	end
	g.FleeGoal = c + dir.Unit * (R.EscapeRadius + 40)
	g.Path = nil
	if #g.Carrying > 0 and not g.Fly then
		g.Humanoid.WalkSpeed = g.Kind.Speed * 0.85
	end
	setBreath(g, false)
end

local function escape(raid: Raid, g: Gnome)
	if g.Kind.Boss then
		raid.Hooks.Notify(`{g.Kind.Name} withdraws into the fog. It will be back.`, "bad")
	end
	for _, item in g.Carrying do
		raid.Hooks.Notify(`A gnome escaped with your {gpuName(item.Gpu)}!`, "bad")
	end
	table.clear(g.Carrying)
	remove(raid, g)
end

-- ── Brains ───────────────────────────────────────────────────────────────

local function pickRack(raid: Raid, g: Gnome, wantCabled: boolean): string?
	local racks = raid.Hooks.GetRacks()
	local options = {}
	for slot, rack in racks do
		local ok = if wantCabled then rack.Net == 2 else hasGpu(rack)
		if ok then
			table.insert(options, { Slot = slot, Dist = flatDist(rackPosition(raid, slot), g.Root.Position) })
		end
	end
	if #options == 0 then
		return nil
	end
	table.sort(options, function(a, b)
		return a.Dist < b.Dist
	end)
	-- Mostly the nearest, sometimes one of the next few, so raids spread out
	return options[raid.Rng:NextInteger(1, math.min(3, #options))].Slot
end

local function thiefThink(raid: Raid, g: Gnome, dt: number)
	local racks = raid.Hooks.GetRacks()
	local slot = g.TargetSlot
	local rack = if slot then racks[slot] else nil
	if not rack or not hasGpu(rack) then
		g.StealTimer = 0
		g.Label.Text = ""
		slot = pickRack(raid, g, false)
		g.TargetSlot = slot
		rack = if slot then racks[slot] else nil
	end
	if not slot or not rack then
		startFlee(raid, g)
		return
	end
	local front = rackPosition(raid, slot) + Vector3.new(0, 0, 3.4 + 0.6 * g.Kind.Scale)
	if flatDist(g.Root.Position, front) > 2.2 * g.Kind.Scale then
		g.StealTimer = 0
		g.Model:SetAttribute("Action", if #g.Carrying > 0 then "Carry" else "")
		moveTo(g, front)
		return
	end
	stop(g)
	face(g, rackPosition(raid, slot))
	g.Model:SetAttribute("Action", "Steal")
	if os.clock() < raid.LockedUntil then
		g.StealTimer = 0
		g.Label.Text = "LOCKED OUT"
		return
	end
	g.StealTimer += dt
	g.Label.Text = "STEALING!"
	if g.StealTimer < R.StealTime then
		return
	end
	g.StealTimer = 0
	local bay = bestGpuBay(rack)
	if not bay then
		return
	end
	-- Yanked straight off its rails; the patch cable is left dangling
	local gpuId = rack.Bays[bay].Id
	rack.Bays[bay] = nil
	table.insert(g.Carrying, { Gpu = gpuId, Slot = slot, Bay = bay })
	attachCarry(g, gpuId)
	raid.Hooks.RacksChanged(slot)
	raid.Hooks.Notify(`A gnome grabbed your {gpuName(gpuId)}! Stop it!`, "bad")
	if #g.Carrying >= g.Kind.Steals then
		startFlee(raid, g)
	end
end

-- Shells and bullets hit turrets harder than people
local TURRET_DAMAGE_MULT = 4

local function nearestTurret(raid: Raid, from: Vector3, range: number): (any?, number)
	local best, bestDist = nil, range
	for _, t in raid.Hooks.GetTurrets() do
		if not t.Disabled then
			local d = (t.Position - from).Magnitude
			if d <= range and t.Type.Taunt and t.Record.Cable == 2 then
				d *= 0.2 -- a lit decoy looks closer than everything else
			end
			if d < bestDist then
				best, bestDist = t, d
			end
		end
	end
	return best, bestDist
end

local function shootTurret(raid: Raid, g: Gnome, turret: any)
	local muzzle = g.Model:FindFirstChild("Muzzle", true) :: Attachment?
	local from = if muzzle then muzzle.WorldPosition else g.Root.Position
	local hit = raid.Rng:NextNumber() < 0.7
	local aim = turret.Position + (if hit then Vector3.zero else Vector3.new(raid.Rng:NextNumber(-3, 3), raid.Rng:NextNumber(0, 2), raid.Rng:NextNumber(-3, 3)))
	raid.Hooks.Fx("EnemyTracer", from, aim)
	g.Model:SetAttribute("ShotAt", os.clock())
	if hit then
		raid.Hooks.DamageTurret(turret, (g.Kind.ShotDamage or 5) * TURRET_DAMAGE_MULT * 0.5 * difficulty(raid).EnemyDamage)
	end
end

local function shootOwner(raid: Raid, g: Gnome, root: BasePart)
	local muzzle = g.Model:FindFirstChild("Muzzle", true) :: Attachment?
	local from = if muzzle then muzzle.WorldPosition else g.Root.Position
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { raid.Folder }
	local aim = root.Position + Vector3.new(0, 0.5, 0)
	local miss = raid.Rng:NextNumber() > 0.7
	if miss then
		aim += Vector3.new(raid.Rng:NextNumber(-4, 4), raid.Rng:NextNumber(-1, 3), raid.Rng:NextNumber(-4, 4))
	end
	local dir = (aim - from).Unit * ((aim - from).Magnitude + 20)
	local result = Workspace:Raycast(from, dir, params)
	local hitPos = if result then result.Position else from + dir
	raid.Hooks.Fx("EnemyTracer", from, hitPos)
	g.Model:SetAttribute("ShotAt", os.clock())
	if result and not miss and result.Instance:IsDescendantOf(root.Parent :: Instance) then
		local humanoid = (root.Parent :: Instance):FindFirstChildOfClass("Humanoid")
		if humanoid then
			hurtPlayer(raid, humanoid, g.Kind.ShotDamage or 0)
		end
	end
end

local function soldierThink(raid: Raid, g: Gnome)
	local range = g.Kind.ShotRange or 50
	local root = ownerRoot(raid, g.Root.Position)
	local turret, turretDist = nearestTurret(raid, g.Root.Position, range)
	local now = os.clock()
	-- A turret closer than the player draws fire
	if turret and (not root or turretDist < (root.Position - g.Root.Position).Magnitude) then
		stop(g)
		face(g, turret.Position)
		g.Model:SetAttribute("Action", "Aim")
		if now >= g.NextShot then
			g.NextShot = now + (g.Kind.ShotInterval or 1) * raid.Rng:NextNumber(0.8, 1.2)
			shootTurret(raid, g, turret)
		end
		return
	end
	if not root then
		g.Model:SetAttribute("Action", "")
		moveTo(g, center(raid))
		return
	end
	local dist = (root.Position - g.Root.Position).Magnitude
	if dist > range * 0.65 then
		moveTo(g, root.Position)
	else
		stop(g)
		face(g, root.Position)
	end
	g.Model:SetAttribute("Action", if dist <= range then "Aim" else "")
	if dist <= range and now >= g.NextShot then
		g.NextShot = now + (g.Kind.ShotInterval or 1) * raid.Rng:NextNumber(0.8, 1.2)
		shootOwner(raid, g, root)
	end
end

local function fireShell(raid: Raid, g: Gnome, target: Vector3, slot: string?)
	local muzzle = g.Model:FindFirstChild("Muzzle", true) :: Attachment?
	local from = if muzzle then muzzle.WorldPosition else g.Root.Position
	local air = g.Fly ~= nil
	local flight = if air then 0.9 + (target - from).Magnitude / 60 else 1.1 + (target - from).Magnitude / 80
	local splash = g.Kind.Splash or R.ShellSplash
	raid.Hooks.Fx(if air then "Bomb" else "Shell", from, target, flight, splash) -- from the air it drops, it isn't lobbed
	g.Model:SetAttribute("ShotAt", os.clock())
	local damage = g.Kind.ShotDamage or 30
	task.delay(flight, function()
		if not raid.Running then
			return
		end
		damageOwner(raid, target, splash, damage)
		for _, t in raid.Hooks.GetTurrets() do
			if (t.Position - target).Magnitude <= splash + 3 then
				raid.Hooks.DamageTurret(t, damage * TURRET_DAMAGE_MULT * difficulty(raid).EnemyDamage)
			end
		end
		if slot then
			local rack = raid.Hooks.GetRacks()[slot]
			if rack and rack.Net == 2 then
				rack.Net = 1
				raid.Hooks.RacksChanged(slot)
				raid.Hooks.Notify(`A {g.Kind.Name} blew a rack's uplink out! Plug it back in.`, "bad")
			end
		end
	end)
end

local function tankThink(raid: Raid, g: Gnome)
	local now = os.clock()
	local range = g.Kind.ShotRange or 70
	local root = ownerRoot(raid, g.Root.Position)
	local playerDist = if root then (root.Position - g.Root.Position).Magnitude else math.huge

	-- The player is the priority when close; otherwise go after the network
	if root and playerDist < range * 0.6 then
		g.Model:SetAttribute("AimAt", root.Position)
		stop(g)
		face(g, root.Position)
		if now >= g.NextShot then
			g.NextShot = now + (g.Kind.ShotInterval or 3)
			fireShell(raid, g, Vector3.new(root.Position.X, GROUND_Y, root.Position.Z), nil)
		end
		return
	end

	-- Then any turret in range
	local turret = nearestTurret(raid, g.Root.Position, range * 0.85)
	if turret then
		g.Model:SetAttribute("AimAt", turret.Position)
		stop(g)
		face(g, turret.Position)
		if now >= g.NextShot then
			g.NextShot = now + (g.Kind.ShotInterval or 3)
			fireShell(raid, g, Vector3.new(turret.Position.X, GROUND_Y, turret.Position.Z), nil)
		end
		return
	end

	local racks = raid.Hooks.GetRacks()
	local slot = g.TargetSlot
	if not slot or not racks[slot] or racks[slot].Net ~= 2 then
		slot = pickRack(raid, g, true)
		g.TargetSlot = slot
	end
	if not slot then
		if root then
			moveTo(g, root.Position)
		else
			moveTo(g, center(raid))
		end
		return
	end
	local target = rackPosition(raid, slot)
	g.Model:SetAttribute("AimAt", target)
	if flatDist(g.Root.Position, target) > range * 0.5 then
		moveTo(g, target)
		return
	end
	stop(g)
	face(g, target)
	if now >= g.NextShot then
		g.NextShot = now + (g.Kind.ShotInterval or 3)
		fireShell(raid, g, target, slot)
	end
end

-- Runs you down and climbs on. Slows you and chews until you jump it loose.
local function grabThink(raid: Raid, g: Gnome, dt: number)
	local latched = g.Latch
	if latched then
		local humanoid = latched.Humanoid
		local gone = flatDist(latched.Root.Position, center(raid)) > R.EscapeRadius + 40
		if gone or not latched.Root.Parent or not humanoid.Parent or humanoid.Health <= 0 then
			unlatch(raid, g, false)
			return
		end
		local d = difficulty(raid)
		humanoid:TakeDamage(math.min((g.Kind.Grab or 5) * d.EnemyDamage, humanoid.MaxHealth * d.GrabShare) * dt)
		return
	end
	local root = ownerRoot(raid, g.Root.Position)
	if os.clock() < g.StunUntil then
		stop(g)
		return
	end
	if g.Label.Text == "DAZED" then
		g.Label.Text = ""
	end
	if not root then
		moveTo(g, center(raid))
		return
	end
	local dist = (root.Position - g.Root.Position).Magnitude
	if dist <= Config.Grab.Reach * math.max(g.Kind.Scale, 1) then
		latch(raid, g, root)
	elseif dist < 25 then
		g.Humanoid:MoveTo(root.Position) -- close enough to just sprint at you
	else
		moveTo(g, root.Position)
	end
end

local deploy: (raid: Raid, kind: Config.GnomeKind, at: Vector3, compute: number, near: Vector3?, summoned: boolean?) -> ()
local waveKind: (kind: Config.GnomeKind, wave: Config.Wave, d: Config.Difficulty) -> Config.GnomeKind
local spawnGnome: (raid: Raid, kind: Config.GnomeKind, at: Vector3, compute: number) -> Gnome

-- ── Air brains ───────────────────────────────────────────────────────────
-- Gyrocopters hover and shoot like soldiers, airships hover and shell like
-- tanks and balloons steal like thieves: those reuse the brains above, with
-- moveTo, stop and face steering the aircraft. Planes and dragons can't stop,
-- so they make runs: in over a target, out the far side, round again.

-- Breaks off a run
local function peelOff(raid: Raid, g: Gnome, fly: Fly)
	local dir = CFrame.Angles(0, raid.Rng:NextNumber(-0.7, 0.7), 0):VectorToWorldSpace(fly.Heading)
	local c = center(raid)
	local goal = g.Root.Position + dir * raid.Rng:NextNumber(80, 115)
	local out = flat(goal - c)
	if out.Magnitude > R.SpawnRadius * 0.8 then
		goal = c + out.Unit * R.SpawnRadius * 0.8 -- not so far out that it's lost in the fog
	end
	fly.Goal = goal
	fly.Phase = "Out"
	fly.PhaseUntil = os.clock() + 100 / math.max(g.Kind.Speed, 1) + 1.5
	fly.Picked = false
	fly.Turret = nil
	fly.Slot = nil
	setBreath(g, false)
end

-- What this run is aimed at: a turret, a cabled rack (bombers) or a player.
-- Chosen once per run; nil if there is nothing left to go for.
local function runTarget(raid: Raid, g: Gnome, fly: Fly, wantRack: boolean): Vector3?
	local pos = g.Root.Position
	if not fly.Picked then
		fly.Picked = true
		local roll = raid.Rng:NextNumber()
		if roll < 0.35 then
			fly.Turret = nearestTurret(raid, pos, 400)
		elseif wantRack and roll < 0.7 then
			fly.Slot = pickRack(raid, g, true)
		end
	end
	local turret = fly.Turret
	if turret and not turret.Disabled then
		return turret.Position
	end
	fly.Turret = nil
	local slot = fly.Slot
	local rack = if slot then raid.Hooks.GetRacks()[slot] else nil
	if slot and rack and rack.Net == 2 then
		return rackPosition(raid, slot)
	end
	fly.Slot = nil
	local root = ownerRoot(raid, pos)
	if root then
		return root.Position
	end
	fly.Turret = nearestTurret(raid, pos, 400)
	return if fly.Turret then fly.Turret.Position else nil
end

-- Dragon fire: everyone and every turret inside the cone ahead of it
local function breathe(raid: Raid, g: Gnome, fly: Fly, range: number)
	local mouth = g.Root.Position
	local cosCone = math.cos(math.rad((g.Kind.Breath or 20) + 6))
	local damage = g.Kind.ShotDamage or 0
	local function inFire(at: Vector3): boolean
		local off = flat(at - mouth)
		return off.Magnitude <= range and (off.Magnitude < 4 or off.Unit:Dot(fly.Heading) >= cosCone)
	end
	for _, root in targetRoots(raid) do
		local humanoid = (root.Parent :: Instance):FindFirstChildOfClass("Humanoid")
		if humanoid and inFire(root.Position) then
			hurtPlayer(raid, humanoid, damage)
		end
	end
	for _, t in raid.Hooks.GetTurrets() do
		if not t.Disabled and inFire(t.Position) then
			raid.Hooks.DamageTurret(t, damage * TURRET_DAMAGE_MULT * 0.5 * difficulty(raid).EnemyDamage)
		end
	end
	g.Model:SetAttribute("ShotAt", os.clock())
end

-- Returns the run's target, how far off it is and how squarely it is ahead;
-- nil while the plane is still coming back round
local function flyRun(raid: Raid, g: Gnome, fly: Fly, wantRack: boolean): (Vector3?, number, number)
	local now = os.clock()
	local pos = g.Root.Position
	if fly.Phase == "Out" then
		if now >= fly.PhaseUntil or flatDist(pos, fly.Goal) < 22 then
			fly.Phase = "In"
			fly.PhaseUntil = now + 14
		end
		return nil, 0, 0
	end
	local target = runTarget(raid, g, fly, wantRack)
	local goal = target or center(raid)
	fly.Goal = goal
	local to = flat(goal - pos)
	local dist = to.Magnitude
	local ahead = if dist > 0.5 then fly.Heading:Dot(to.Unit) else 1
	if not target then
		-- nobody home: it circles
		if dist < 15 or now >= fly.PhaseUntil then
			peelOff(raid, g, fly)
		end
		return nil, 0, 0
	end
	return target, dist, ahead
end

local function strafeThink(raid: Raid, g: Gnome)
	local fly = g.Fly :: Fly
	local now = os.clock()
	local target, dist, ahead = flyRun(raid, g, fly, false)
	if not target then
		setBreath(g, false)
		return
	end
	local range = g.Kind.ShotRange or 60
	local interval = g.Kind.ShotInterval or 0.3
	local firing = dist <= range and ahead > 0.93
	if g.Kind.Breath then
		setBreath(g, firing)
		if firing and now >= g.NextShot then
			g.NextShot = now + interval
			breathe(raid, g, fly, range)
		end
	elseif firing and now >= g.NextShot then
		g.NextShot = now + math.max(interval, 0.18)
		-- guns faster than it thinks get their extra rounds off in the same burst
		for _ = 1, math.clamp(math.floor(0.2 / interval + 0.5), 1, 3) do
			local root = ownerRoot(raid, g.Root.Position)
			if fly.Turret then
				shootTurret(raid, g, fly.Turret)
			elseif root then
				shootOwner(raid, g, root)
			end
		end
	end
	if dist < 10 or (ahead < 0 and dist < range) or now >= fly.PhaseUntil then
		peelOff(raid, g, fly)
	end
end

local function bomberThink(raid: Raid, g: Gnome)
	local fly = g.Fly :: Fly
	local now = os.clock()
	local target, dist, ahead = flyRun(raid, g, fly, true)
	if not target then
		return
	end
	if dist < g.Kind.Speed * 0.45 + 3 and ahead > 0.3 and now >= g.NextShot then
		g.NextShot = now + (g.Kind.ShotInterval or 1)
		fireShell(raid, g, Vector3.new(target.X, GROUND_Y, target.Z), fly.Slot)
		peelOff(raid, g, fly)
	elseif dist < 8 or (ahead < 0 and dist < 40) or now >= fly.PhaseUntil then
		peelOff(raid, g, fly)
	end
end

-- Something on the ground arrives from `g`, under a parachute
local function paradrop(raid: Raid, g: Gnome, id: string, summoned: boolean)
	local kind: Config.GnomeKind? = nil
	for _, k in Config.GnomeKinds do
		if k.Id == id then
			kind = k
		end
	end
	if not kind or raid.Count + raid.Spawning >= R.MaxAlive + Config.Boss.MaxSummoned then
		return
	end
	if raid.Wave then
		kind = waveKind(kind, raid.Wave, difficulty(raid))
	end
	local from = g.Root.Position
	local a = raid.Rng:NextNumber(0, math.pi * 2)
	local r = raid.Rng:NextNumber(1, 4) * math.max(kind.Scale, 1)
	local t = spawnGnome(raid, kind, from + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r), Config.ComputePower(raid.Hooks.GetRacks()))
	t.Summoned = summoned
	t.Bounty = math.floor(t.Bounty * Config.Air.DropBounty)
	raid.Hooks.Set("GnomesLeft", raid.Count + raid.Spawning)
	local height = from.Y - bodyRadius(g.Kind) * 0.4 - t.Root.Position.Y
	if height < 3 then
		return
	end
	t.Model:PivotTo(t.Model:GetPivot() + Vector3.new(0, height, 0))
	local s = kind.Scale
	local canopy = ellipsoid(t.Model, t.Root, Vector3.new(4.5, 2.4, 4.5) * s, CFrame.new(0, 4.2 * s, 0), rgb(235, 235, 225))
	canopy.Material = Enum.Material.Fabric
	local at = Instance.new("Attachment")
	at.Parent = t.Root
	local chute = Instance.new("LinearVelocity")
	chute.Attachment0 = at
	chute.RelativeTo = Enum.ActuatorRelativeTo.World
	chute.VelocityConstraintMode = Enum.VelocityConstraintMode.Line
	chute.LineDirection = -Vector3.yAxis
	chute.LineVelocity = 13
	chute.MaxForce = math.huge
	chute.Parent = t.Root
	task.delay(math.max(height - 1.5, 0) / 13, function()
		chute:Destroy()
		at:Destroy()
		canopy:Destroy()
	end)
end

-- A boss keeps calling reinforcements: up through the floor around it, or,
-- from a boss that flies, off its deck and out of its hold
local function summon(raid: Raid, g: Gnome)
	local kind: Config.GnomeKind? = nil
	for _, k in Config.GnomeKinds do
		if k.Id == g.Kind.Summons then
			kind = k
		end
	end
	if not kind then
		return
	end
	local base = kind
	if raid.Wave then
		kind = waveKind(kind, raid.Wave, difficulty(raid))
	end
	local alive = 0
	for _, other in raid.Gnomes do
		if other.Summoned then
			alive += 1
		end
	end
	local compute = Config.ComputePower(raid.Hooks.GetRacks())
	for i = 1, Config.Boss.SummonCount do
		if alive >= Config.Boss.MaxSummoned or raid.Count + raid.Spawning >= R.MaxAlive + Config.Boss.MaxSummoned then
			return
		end
		alive += 1
		raid.Hooks.Fx("Summon", g.Root.Position)
		if kind.Flies then
			-- launched: one off each side
			local side = g.Root.CFrame.RightVector * (if i % 2 == 1 then 1 else -1) * (bodyRadius(g.Kind) * 0.5 + 3)
			local wing = spawnGnome(raid, kind, g.Root.Position + side, compute)
			wing.Summoned = true
			wing.Bounty = math.floor(wing.Bounty * 0.25)
			raid.Hooks.Set("GnomesLeft", raid.Count + raid.Spawning)
		elseif g.Fly then
			paradrop(raid, g, base.Id, true)
		else
			raid.Spawning += 1
			deploy(raid, kind, g.Root.Position, compute, g.Root.Position, true)
		end
	end
end

local function runGnome(raid: Raid, g: Gnome)
	local last = os.clock()
	while g.Alive and raid.Running do
		task.wait(0.2)
		if not g.Alive or not raid.Running or not g.Model.Parent then
			break
		end
		local now = os.clock()
		local dt = now - last
		last = now
		if g.Root.Position.Y < -50 then
			escape(raid, g)
			break
		end
		local speed = g.Kind.Speed
			* (if g.Fleeing and #g.Carrying > 0 then 0.85 else 1)
			* (if now < g.ChillUntil then g.ChillFactor else 1)
		if not g.Fly and math.abs(g.Humanoid.WalkSpeed - speed) > 0.01 then
			g.Humanoid.WalkSpeed = speed -- flyers read the same numbers in flyLoop
		end
		local wave = raid.Wave
		if not g.Fleeing and now - g.Born > R.Lifetime * (if wave and not g.Kind.Boss then wave.Lifetime or 1 else 1) then
			startFlee(raid, g)
		end
		if g.Kind.Blink and not g.Latch and now >= g.NextBlink and now >= g.StunUntil then
			-- Glitch wave: it skips a few studs along the way it was heading
			g.NextBlink = now + raid.Rng:NextNumber(2, 4.5)
			local dir = if g.Fly then flat(g.Fly.Vel) else flat(g.Humanoid.MoveDirection)
			if dir.Magnitude > 0.1 then
				local from = g.Root.Position
				g.Root.CFrame += dir.Unit * g.Kind.Blink
				raid.Hooks.Fx("Blink", from, g.Root.Position)
			end
		end
		if g.Kind.Summons and not g.Fleeing and now >= g.NextSummon then
			g.NextSummon = now + Config.Boss.SummonEvery
			summon(raid, g)
		end
		local drops = g.Kind.Drops
		if drops and g.Fly and not g.Fleeing and g.Dropped < (g.Kind.DropCount or 0) and now >= g.NextDrop and flatDist(g.Root.Position, center(raid)) < 70 then
			-- over the racks: out they go
			g.NextDrop = now + 1.4
			g.Dropped += 1
			paradrop(raid, g, drops, false)
		end
		local brain = Config.GnomeBrain(g.Kind)
		if g.Fleeing then
			unlatch(raid, g, false)
			if flatDist(g.Root.Position, center(raid)) > R.EscapeRadius then
				escape(raid, g)
				break
			end
			moveTo(g, g.FleeGoal :: Vector3)
		elseif brain == "Grab" then
			grabThink(raid, g, dt)
		elseif brain == "Thief" then
			thiefThink(raid, g, dt)
		elseif brain == "Soldier" then
			soldierThink(raid, g)
		elseif brain == "Tank" then
			tankThink(raid, g)
		elseif brain == "Strafe" and g.Fly then
			strafeThink(raid, g)
		elseif brain == "Bomber" and g.Fly then
			bomberThink(raid, g)
		end
	end
end

function spawnGnome(raid: Raid, kind: Config.GnomeKind, at: Vector3, compute: number): Gnome
	local c = center(raid)
	local model: Model, root: BasePart, humanoid: Humanoid
	if kind.Flies then
		model, root = buildFlyer(kind, at, c - at)
		humanoid = nil :: any
	else
		model, root, humanoid = buildGnome(kind, at, c - at)
	end
	local d = difficulty(raid)
	local mult = Config.GnomeMultiplier(compute, d)
	local coop = Config.CoopScale(#raid.Hooks.Targets(), d)
	local fill, label = healthBar(root, kind)
	local isTank = Config.GnomeBase(kind) == "Tank"
	local radius = if isTank then 6 * kind.Scale else 1.3 * kind.Scale
	local g: Gnome = {
		Kind = kind,
		Model = model,
		Root = root,
		Humanoid = humanoid,
		Fly = nil,
		Clip = kind.Flies == nil and radius >= Config.Air.Clip,
		Dropped = 0,
		NextDrop = 0,
		Health = kind.Health * mult * coop.Health,
		MaxHealth = kind.Health * mult * coop.Health,
		Bounty = math.floor(kind.Bounty * mult * coop.Bounty * d.Bounty),
		Alive = true,
		ChillUntil = 0,
		ChillFactor = 1,
		Fleeing = false,
		FleeGoal = nil,
		Born = os.clock(),
		Carrying = {},
		CarryParts = {},
		Bar = fill,
		Label = label,
		TargetSlot = nil,
		StealTimer = 0,
		NextShot = os.clock() + 1.5,
		Path = nil,
		PathIndex = 1,
		PathGoal = nil,
		PathTime = 0,
		Computing = false,
		Latch = nil,
		StunUntil = 0,
		Summoned = false,
		NextSummon = os.clock() + 5,
		NextBlink = os.clock() + 2,
		Agent = {
			AgentRadius = radius,
			AgentHeight = if isTank then 7 else 4.5 * kind.Scale,
			AgentCanJump = false,
			AgentCanClimb = false,
			WaypointSpacing = 8,
		},
	}
	if g.Clip then
		setGroup(g, "GnomesBig")
	end
	if kind.Flies then
		takeOff(g, raid)
	end
	model.Parent = raid.Folder
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	raid.Gnomes[model] = g
	raid.Count += 1
	if kind.Boss then
		setBoss(raid, g)
		raid.Hooks.Notify(`BOSS:  {string.upper(kind.Name)}`, "alert")
		if kind.Line then
			raid.Hooks.Notify(`"{kind.Line}"`, "bad")
		end
	end
	task.spawn(runGnome, raid, g)
	if g.Fly then
		task.spawn(flyLoop, raid, g)
	end
	return g
end

-- Somewhere a tunnelling gnome can come up: by you if it's after you, else in
-- among the racks. Nil if every spot tried is sealed by a thumper.
local function burrowSpot(raid: Raid, kind: Config.GnomeKind, near: Vector3?): Vector3?
	local B = Config.Burrow
	local around, minR, maxR = center(raid), B.MinRadius, B.MaxRadius
	local root = ownerRoot(raid)
	if near then
		around, minR, maxR = near, 5 + 2 * kind.Scale, 12 + 2 * kind.Scale
	elseif Config.GnomeBrain(kind) == "Grab" and root then
		around, minR, maxR = root.Position, 7, 14
	end
	local racks = raid.Hooks.GetRacks()
	for _ = 1, 14 do
		local a = raid.Rng:NextNumber(0, math.pi * 2)
		local r = raid.Rng:NextNumber(minR, maxR)
		local spot = Vector3.new(around.X + math.cos(a) * r, GROUND_Y, around.Z + math.sin(a) * r)
		local ok = true
		for _, t in raid.Hooks.GetTurrets() do
			local tt = t.Type
			if flatDist(t.Position, spot) < tt.Footprint / 2 + 2 then
				ok = false
			elseif tt.NoBurrow and not t.Disabled and t.Record.Cable == 2 and flatDist(t.Position, spot) <= tt.Range then
				ok = false
			end
		end
		for slot in racks do
			if ok and flatDist(rackPosition(raid, slot), spot) < 4 + kind.Scale then
				ok = false
			end
		end
		-- Not up through the desk, the core or the rest of the furniture
		for _, fixture in { Config.Build.Core, Config.Build.Breaker, Config.Build.Depot, Config.Build.Desk, Config.MatrixSpot, Config.Elevator.Spot } do
			local at = (raid.Hooks.Origin * CFrame.new(fixture.X, GROUND_Y, fixture.Z)).Position
			if ok and flatDist(at, spot) < 6 + 1.5 * kind.Scale then
				ok = false
			end
		end
		if ok then
			return spot
		end
	end
	return nil
end

-- Puts one gnome into the raid: walking in from `at`, or up through the floor.
-- Always settles one count of raid.Spawning.
function deploy(raid: Raid, kind: Config.GnomeKind, at: Vector3, compute: number, near: Vector3?, summoned: boolean?)
	local set = raid.Hooks.Set
	local spot = if (kind.Burrow or near) and not kind.Flies then burrowSpot(raid, kind, near) else nil
	if not spot then
		raid.Spawning -= 1
		if near then
			-- Summoned into sealed ground: it never arrives
			set("GnomesLeft", raid.Count + raid.Spawning)
			return
		end
		spawnGnome(raid, kind, at, compute).Summoned = summoned == true
		set("GnomesLeft", raid.Count + raid.Spawning)
		return
	end
	raid.Hooks.Fx("Burrow", spot, Config.Burrow.Warning, kind.Scale)
	task.delay(Config.Burrow.Warning, function()
		raid.Spawning -= 1
		if raid.Running then
			local g = spawnGnome(raid, kind, spot, compute)
			g.Summoned = summoned == true
			if summoned then
				g.Bounty = math.floor(g.Bounty * 0.25)
			end
			g.Root.AssemblyLinearVelocity = Vector3.new(0, 28 + 6 * kind.Scale, 0)
			raid.Hooks.Fx("Erupt", spot, kind.Scale)
			set("GnomesLeft", raid.Count + raid.Spawning)
		end
	end)
end

-- ── Raid director ────────────────────────────────────────────────────────

-- A kind as this special wave sends it: same gnome, different numbers
function waveKind(kind: Config.GnomeKind, wave: Config.Wave, d: Config.Difficulty): Config.GnomeKind
	local k = table.clone(kind)
	k.Health *= 1 + ((wave.Health or 1) - 1) * (if (wave.Health or 1) > 1 then d.WaveHealth else 1)
	k.Speed *= wave.Speed or 1
	k.Bounty = math.max(math.floor(k.Bounty * (wave.Bounty or 1)), 1)
	if kind.Flies and not kind.Boss then
		k.Scale *= math.clamp(wave.Scale or 1, 0.6, 1.25) -- there is a ceiling
	elseif not kind.Boss then
		k.Scale *= wave.Scale or 1 -- bosses are already as big as the room allows
	end
	if wave.AllBurrow and not kind.Flies then
		k.Burrow = true
	end
	k.Blink = wave.Blink
	k.Tint = wave.Tint
	k.TintMaterial = wave.TintMaterial
	k.Sparkle = wave.Sparkle
	return k
end

-- Spends `budget` on the newest `keep` of these kinds, by weight
local function draw(raid: Raid, kinds: { Config.GnomeKind }, keep: number, budget: number, max: number): { Config.GnomeKind }
	local unlocked = table.clone(kinds)
	table.sort(unlocked, function(a, b)
		return a.UnlockCompute < b.UnlockCompute
	end)
	-- Only the newest few kinds turn up: the old guard retires as worse things arrive
	while #unlocked > keep do
		table.remove(unlocked, 1)
	end
	local totalWeight = 0
	local cheapest = math.huge
	for _, kind in unlocked do
		totalWeight += kind.Weight
		cheapest = math.min(cheapest, kind.Cost)
	end
	local list = {}
	local guard = 0
	while #unlocked > 0 and budget > 0 and #list < max and guard < 500 do
		guard += 1
		local pick = raid.Rng:NextNumber(0, totalWeight)
		local chosen = unlocked[1]
		for _, kind in unlocked do
			pick -= kind.Weight
			if pick <= 0 then
				chosen = kind
				break
			end
		end
		if chosen.Cost <= budget then
			table.insert(list, chosen)
			budget -= chosen.Cost
		elseif budget < cheapest then
			break
		end
	end
	return list
end

-- The column on the ground plus, once anything that flies has noticed you,
-- an air wing paid for out of the same budget
local function compose(raid: Raid, compute: number, budgetMult: number, airShare: number): { Config.GnomeKind }
	local budget = math.max(math.floor(Config.RaidBudget(compute) * budgetMult), 1)
	local maxAlive = math.floor(R.MaxAlive * math.clamp(budgetMult, 1, 1.75))
	local ground, air = {}, {}
	for _, kind in Config.GnomeKinds do
		if compute >= kind.UnlockCompute and not kind.Boss then
			table.insert(if kind.Flies then air else ground, kind)
		end
	end
	local share = if #air > 0 then math.clamp(airShare, 0, 1) else 0
	local wing = draw(raid, air, Config.Air.Kinds, math.floor(budget * share), math.max(Config.Air.MaxAlive, math.floor(maxAlive * 0.6 * share)))
	local list = draw(raid, ground, Config.RaidKinds, budget - math.floor(budget * share), maxAlive - #wing)
	for _, kind in wing do
		table.insert(list, kind)
	end
	-- Big units lead the column
	table.sort(list, function(a, b)
		return a.Cost > b.Cost
	end)
	return list
end

local worldWave: Config.Wave? = nil

local firstFlyer = math.huge
for _, kind in Config.GnomeKinds do
	if kind.Flies and not kind.Boss then
		firstFlyer = math.min(firstFlyer, kind.UnlockCompute)
	end
end

local function launch(raid: Raid, compute: number)
	raid.RaidNumber += 1
	raid.Deaths = 0
	raid.Routed = false
	local wave: Config.Wave? = Config.GetWave(raid.ForceWave)
	raid.ForceWave = nil
	local d = difficulty(raid)
	if not wave and raid.RaidNumber >= Config.WaveRules.FirstRaid and raid.Rng:NextNumber() < d.WaveOdds then
		wave = worldWave -- the same weather on every floor (Easy layers dodge it more often than not)
	end
	if wave and wave.AirShare and compute < firstFlyer then
		wave = nil -- nothing that flies has found this floor yet
	end
	raid.Wave = wave
	raid.Hooks.Set("Wave", if wave then wave.Id else "")
	local coop = Config.CoopScale(#raid.Hooks.Targets(), d)
	local list = compose(raid, compute, (if wave then wave.Budget or 1 else 1) * coop.Budget, if wave and wave.AirShare then wave.AirShare else Config.Air.Share)
	local c = center(raid)
	local boss: Config.GnomeKind? = nil
	if raid.RaidNumber % Config.Boss.Every == 0 then
		for _, kind in Config.GnomeKinds do
			if kind.Boss and compute >= kind.UnlockCompute and (not boss or kind.UnlockCompute > boss.UnlockCompute) then
				boss = kind
			end
		end
	end
	local squads = math.clamp(math.ceil(#list / 10), 1, 3)
	local angles = {}
	for i = 1, squads do
		angles[i] = raid.Rng:NextNumber(0, math.pi * 2)
	end

	local counts: { [string]: number } = {}
	for _, kind in list do
		counts[kind.Name] = (counts[kind.Name] or 0) + 1
	end
	local parts = {}
	for _, kind in Config.GnomeKinds do
		local n = counts[kind.Name]
		if n then
			local plural = if kind.Id == "Thief" then "Gnome Thieves" else kind.Name .. "s"
			table.insert(parts, `{n} {if n > 1 then plural else kind.Name}`)
		end
	end
	local crewNote = if coop.Crew > 1 then ` (sized for a crew of {coop.Crew})` else ""
	raid.Hooks.Notify((if boss then "BOSS RAID! " else "RAID! ") .. table.concat(parts, ", ") .. crewNote, "alert")
	if boss then
		table.insert(list, math.min(4, #list + 1), boss) -- it lets a few of the others go first
	end
	if wave then
		local sent: { [Config.GnomeKind]: Config.GnomeKind } = {}
		for i, kind in list do
			sent[kind] = sent[kind] or waveKind(kind, wave, d)
			list[i] = sent[kind]
		end
	end

	raid.Spawning = #list
	raid.Hooks.Set("GnomesLeft", raid.Count + raid.Spawning)
	task.spawn(function()
		for i, kind in list do
			if not raid.Running then
				return
			end
			if raid.Routed then
				raid.Spawning -= #list - i + 1 -- the rest of the column turns around
				return
			end
			local a = angles[(i - 1) % squads + 1] + raid.Rng:NextNumber(-0.12, 0.12)
			local r = R.SpawnRadius + raid.Rng:NextNumber(-8, 8)
			local at = c + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
			deploy(raid, kind, at, compute)
			task.wait(if bodyRadius(kind) >= 5 then 1.2 else 0.35)
		end
	end)
end

local function setState(raid: Raid, state: string)
	raid.State = state
	raid.Hooks.Set("RaidState", state)
end

local function direct(raid: Raid)
	local set = raid.Hooks.Set
	while raid.Running do
		task.wait(0.5)
		if not raid.Running then
			break
		end
		local compute = Config.ComputePower(raid.Hooks.GetRacks())
		set("Compute", compute)
		set("Threat", Config.ThreatLevel(compute))
		local now = os.clock()

		if raid.State == "Calm" then
			if compute <= 0 then
				raid.NextAt = nil
				set("RaidAt", 0)
			else
				if not raid.NextAt then
					raid.NextAt = now + (if raid.HadRaid then difficulty(raid).Interval else difficulty(raid).FirstDelay)
				elseif #raid.Hooks.Targets() == 0 then
					raid.NextAt += 0.5 -- nobody on this layer: the clock stands still
				end
				local remaining = (raid.NextAt :: number) - now
				set("RaidAt", Workspace:GetServerTimeNow() + remaining)
				if remaining <= difficulty(raid).Warning then
					setState(raid, "Incoming")
					raid.Hooks.Notify("Gnomes are coming for your GPUs!", "alert")
				end
			end
		elseif raid.State == "Incoming" then
			if now >= (raid.NextAt or 0) then
				if compute <= 0 then
					setState(raid, "Calm")
					raid.NextAt = nil
				else
					raid.HadRaid = true
					setState(raid, "Active")
					launch(raid, compute)
				end
			end
		elseif raid.State == "Active" then
			if raid.Routed then
				-- stragglers that were still tunnelling in leave too
				for _, g in table.clone(raid.Gnomes) do
					escape(raid, g)
				end
			end
			if raid.Count <= 0 and raid.Spawning <= 0 then
				raid.Wave = nil
				set("Wave", "")
				setState(raid, "Calm")
				raid.NextAt = now + difficulty(raid).Interval
				if raid.Routed then
					raid.Routed = false
				else
					raid.Hooks.Notify("Raid over. The gnomes retreat... for now.", "good")
				end
				raid.Hooks.RaidEnded()
			end
		end
	end
end

-- ── Public API ───────────────────────────────────────────────────────────

function GnomeService.Start(hooks: Hooks): Raid
	local folder = Instance.new("Folder")
	folder.Name = "Gnomes"
	folder.Parent = hooks.Parent
	local raid: Raid = {
		Hooks = hooks,
		Gnomes = {},
		Count = 0,
		State = "Calm",
		NextAt = nil,
		HadRaid = false,
		Spawning = 0,
		Running = true,
		Folder = folder,
		Rng = Random.new(),
		RaidNumber = 0,
		Wave = nil,
		ForceWave = nil,
		Boss = nil,
		Deaths = 0,
		Routed = false,
		BountyScale = 1,
		ExtraDeaths = 0,
		LockedUntil = 0,
		Slowed = {},
		Easy = false,
	}
	hooks.Set("Wave", "")
	hooks.Set("BossName", "")
	hooks.Set("BossHealth", 0)
	hooks.Set("RaidState", "Calm")
	hooks.Set("GnomesLeft", 0)
	task.spawn(direct, raid)
	return raid
end

-- Ends the raid, quietly handing every carried GPU back to its rack.
-- Studio testing: drop one gnome of a kind near the racks, as tough as `compute` makes it
function GnomeService.SpawnKind(raid: Raid, id: string, offset: Vector3, compute: number)
	for _, kind in Config.GnomeKinds do
		if kind.Id == id then
			raid.Spawning += 1
			deploy(raid, kind, center(raid) + offset, compute)
		end
	end
end

-- The special wave every floor's raids are right now (nil: ordinary raids)
function GnomeService.SetWorldWave(id: string?)
	worldWave = Config.GetWave(id)
end

-- A player on the layer died. Returns true if that was one death too many and
-- the raid is lost: every gnome leaves at once, with whatever it is carrying.
function GnomeService.PlayerDied(raid: Raid): boolean
	if raid.State ~= "Active" or raid.Routed then
		return false
	end
	raid.Deaths += 1
	local crew = math.max(#raid.Hooks.Targets(), 1)
	local limit = Config.Rout.Deaths + (crew - 1) * difficulty(raid).RoutPerExtra + raid.ExtraDeaths
	if raid.Deaths < limit then
		local left = limit - raid.Deaths
		raid.Hooks.Notify(`Down {raid.Deaths}/{limit}. {left} more and the gnomes take the floor.`, "bad")
		return false
	end
	raid.Routed = true
	for _, g in table.clone(raid.Gnomes) do
		if g.Kind.Boss then
			raid.Hooks.Notify(`{g.Kind.Name} laughs and walks out.`, "bad")
			table.clear(g.Carrying) -- its loot goes with it, without a line per card
			remove(raid, g)
		else
			escape(raid, g)
		end
	end
	return true
end

-- Cuts the calm short: the "incoming" warning starts now. Returns the seconds
-- skipped, or nil if there is no countdown worth skipping.
function GnomeService.CallEarly(raid: Raid): number?
	if raid.State ~= "Calm" or not raid.NextAt then
		return nil
	end
	local now = os.clock()
	local warning = difficulty(raid).Warning
	local skipped = (raid.NextAt :: number) - warning - now
	if skipped < Config.SkipRaid.MinSeconds then
		return nil
	end
	raid.NextAt = now + warning -- the director sees this and sounds the warning
	return skipped
end

-- Switches the layer between Normal and Easy. Only while no raid is on; the
-- countdown to the next one stretches or shrinks to the new pace.
function GnomeService.SetEasy(raid: Raid, easy: boolean): boolean
	if raid.State == "Active" then
		return false
	end
	if raid.Easy ~= easy then
		local before = difficulty(raid)
		raid.Easy = easy
		local after = difficulty(raid)
		if raid.State == "Calm" and raid.NextAt and raid.HadRaid then
			raid.NextAt = math.max((raid.NextAt :: number) + after.Interval - before.Interval, os.clock() + after.Warning + 1)
		end
	end
	return true
end

-- Studio testing: the next raid will be this special wave, and starts in a few seconds
function GnomeService.ForceWave(raid: Raid, id: string)
	raid.ForceWave = id
end

function GnomeService.Stop(raid: Raid)
	raid.Running = false
	for _, g in raid.Gnomes do
		unlatch(raid, g, false)
		returnGpus(raid, g, false)
		g.Alive = false
		g.Model:Destroy()
	end
	table.clear(raid.Gnomes)
	raid.Folder:Destroy()
end

function GnomeService.Find(raid: Raid, inst: Instance?): Gnome?
	while inst and inst ~= Workspace do
		if inst:IsA("Model") and raid.Gnomes[inst] then
			return raid.Gnomes[inst]
		end
		inst = inst.Parent
	end
	return nil
end

function GnomeService.Damage(raid: Raid, g: Gnome, amount: number)
	if not g.Alive then
		return
	end
	g.Health -= amount
	g.Bar.Size = UDim2.fromScale(math.clamp(g.Health / g.MaxHealth, 0, 1), 1)
	if raid.Boss == g then
		raid.Hooks.Set("BossHealth", math.clamp(g.Health / g.MaxHealth, 0, 1))
	end
	if g.Health <= 0 then
		kill(raid, g)
	end
end

-- Cold: the gnome walks at `factor` of its speed for a while (bosses shrug half of it off)
function GnomeService.Chill(g: Gnome, factor: number, seconds: number)
	if g.Kind.Boss then
		factor = 1 - (1 - factor) * 0.5
	end
	g.ChillFactor = factor
	g.ChillUntil = os.clock() + seconds
	if g.Model:GetAttribute("Chilled") ~= true then
		g.Model:SetAttribute("Chilled", true)
	end
end

-- How far from its middle a gnome's body reaches (airships are a lot wider than thieves)
function GnomeService.BodyRadius(g: Gnome): number
	return bodyRadius(g.Kind)
end

-- groundOnly: a slam or a wash of fire along the floor, which nothing flying feels
function GnomeService.DamageArea(raid: Raid, at: Vector3, radius: number, amount: number, groundOnly: boolean?)
	local hit = {}
	for _, g in raid.Gnomes do
		local reach = radius + bodyRadius(g.Kind)
		if (g.Root.Position - at).Magnitude <= reach and not (groundOnly and g.Fly) then
			table.insert(hit, g)
		end
	end
	for _, g in hit do
		GnomeService.Damage(raid, g, amount)
	end
end

function GnomeService.Folder(raid: Raid): Folder
	return raid.Folder
end

return GnomeService
