--!strict
-- Gnome raids. Each player gets a raid director that sends waves of gnomes out
-- of the fog. Thieves and brutes walk up to racks and carry GPUs off into the
-- fog; soldiers shoot the player; tanks shell the player and knock racks
-- offline. The more compute you run, the bigger the raids get.

local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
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

export type Hooks = {
	Owner: Player,
	Origin: CFrame,
	Parent: Instance,
	GetRacks: () -> { [string]: Config.Rack },
	RacksChanged: (slot: string) -> (),
	StorePart: (partId: string) -> boolean, -- put a recovered part on the delivery pallet
	AddCash: (amount: number) -> (),
	Notify: (message: string, kind: string) -> (), -- kind: "good" | "bad" | "alert"
	Fx: (kind: string, ...any) -> (),
	-- Defenses the gnomes shoot back at: anything with Position and Disabled
	GetTurrets: () -> { [any]: any },
	DamageTurret: (turret: any, amount: number) -> (),
	RaidEnded: () -> (),
}

type Carried = { Gpu: string, Slot: string, Bay: string }

export type Gnome = {
	Kind: Config.GnomeKind,
	Model: Model,
	Root: BasePart,
	Humanoid: Humanoid,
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

local function ownerRoot(raid: Raid): BasePart?
	local character = raid.Hooks.Owner.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not humanoid or humanoid.Health <= 0 or not root then
		return nil
	end
	if flatDist(root.Position, center(raid)) > R.EscapeRadius then
		return nil
	end
	return root
end

local function damageOwner(raid: Raid, at: Vector3, radius: number, amount: number)
	local root = ownerRoot(raid)
	if not root then
		return
	end
	local dist = (root.Position - at).Magnitude
	if dist > radius then
		return
	end
	local humanoid = (root.Parent :: Instance):FindFirstChildOfClass("Humanoid")
	if humanoid then
		local falloff = if radius > 0 then 1 - 0.5 * (dist / radius) else 1
		humanoid:TakeDamage(amount * falloff)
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
local LOOKS: { [string]: Look } = {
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

local function restyle(model: Model, root: BasePart, kind: Config.GnomeKind)
	local look = LOOKS[kind.Id]
	if not look then
		return
	end
	local head: BasePart? = nil
	local torso: BasePart? = nil
	local painted = false
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d ~= root then
			local key = string.match(d.Name, "_(%w+)$")
			if key then
				painted = true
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

local function healthBar(root: BasePart, kind: Config.GnomeKind): (Frame, TextLabel)
	local big = Config.GnomeBase(kind) == "Tank"
	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.fromOffset(if big then 110 else 60, 22)
	billboard.StudsOffset = Vector3.new(0, if big then 7 else 3.6 * kind.Scale, 0)
	billboard.MaxDistance = 150
	billboard.AlwaysOnTop = true
	billboard.Adornee = root
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, 0, 0, 12)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.TextColor3 = Color3.fromRGB(255, 80, 80)
	label.TextStrokeTransparency = 0.3
	label.Text = ""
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
	g.Humanoid:MoveTo(g.Root.Position)
end

local function face(g: Gnome, target: Vector3)
	local pos = g.Root.Position
	local look = flat(target - pos)
	if look.Magnitude > 0.1 then
		g.Root.CFrame = CFrame.lookAt(pos, pos + look)
	end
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

local function remove(raid: Raid, g: Gnome)
	if not g.Alive then
		return
	end
	g.Alive = false
	raid.Gnomes[g.Model] = nil
	raid.Count -= 1
	g.Model:Destroy()
	raid.Hooks.Owner:SetAttribute("GnomesLeft", raid.Count + raid.Spawning)
end

local function kill(raid: Raid, g: Gnome)
	if not g.Alive then
		return
	end
	raid.Hooks.Fx("Poof", g.Root.Position, g.Bounty, Config.GnomeBase(g.Kind) == "Tank")
	raid.Hooks.AddCash(g.Bounty)
	returnGpus(raid, g, true)
	remove(raid, g)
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
	if #g.Carrying > 0 then
		g.Humanoid.WalkSpeed = g.Kind.Speed * 0.85
	end
end

local function escape(raid: Raid, g: Gnome)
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
		raid.Hooks.DamageTurret(turret, (g.Kind.ShotDamage or 5) * TURRET_DAMAGE_MULT * 0.5)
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
			humanoid:TakeDamage(g.Kind.ShotDamage or 0)
		end
	end
end

local function soldierThink(raid: Raid, g: Gnome)
	local range = g.Kind.ShotRange or 50
	local root = ownerRoot(raid)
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
	local flight = 1.1 + (target - from).Magnitude / 80
	raid.Hooks.Fx("Shell", from, target, flight, R.ShellSplash)
	g.Model:SetAttribute("ShotAt", os.clock())
	local damage = g.Kind.ShotDamage or 30
	task.delay(flight, function()
		if not raid.Running then
			return
		end
		damageOwner(raid, target, R.ShellSplash, damage)
		for _, t in raid.Hooks.GetTurrets() do
			if (t.Position - target).Magnitude <= R.ShellSplash + 3 then
				raid.Hooks.DamageTurret(t, damage * TURRET_DAMAGE_MULT)
			end
		end
		if slot then
			local rack = raid.Hooks.GetRacks()[slot]
			if rack and rack.Net == 2 then
				rack.Net = 1
				raid.Hooks.RacksChanged(slot)
				raid.Hooks.Notify("A gnome tank blew a rack's uplink out! Plug it back in.", "bad")
			end
		end
	end)
end

local function tankThink(raid: Raid, g: Gnome)
	local now = os.clock()
	local range = g.Kind.ShotRange or 70
	local root = ownerRoot(raid)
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
		if not g.Fleeing and now - g.Born > R.Lifetime then
			startFlee(raid, g)
		end
		if g.Fleeing then
			if flatDist(g.Root.Position, center(raid)) > R.EscapeRadius then
				escape(raid, g)
				break
			end
			moveTo(g, g.FleeGoal :: Vector3)
		elseif g.Kind.Steals > 0 then
			thiefThink(raid, g, dt)
		elseif Config.GnomeBase(g.Kind) == "Soldier" then
			soldierThink(raid, g)
		elseif Config.GnomeBase(g.Kind) == "Tank" then
			tankThink(raid, g)
		end
	end
end

local function spawnGnome(raid: Raid, kind: Config.GnomeKind, at: Vector3, compute: number)
	local c = center(raid)
	local model, root, humanoid = buildGnome(kind, at, c - at)
	local mult = Config.GnomeMultiplier(compute)
	local fill, label = healthBar(root, kind)
	local isTank = Config.GnomeBase(kind) == "Tank"
	local radius = if isTank then 6 * kind.Scale else 1.3 * kind.Scale
	local g: Gnome = {
		Kind = kind,
		Model = model,
		Root = root,
		Humanoid = humanoid,
		Health = kind.Health * mult,
		MaxHealth = kind.Health * mult,
		Bounty = math.floor(kind.Bounty * mult),
		Alive = true,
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
		Agent = {
			AgentRadius = radius,
			AgentHeight = if isTank then 7 else 4.5 * kind.Scale,
			AgentCanJump = false,
			AgentCanClimb = false,
			WaypointSpacing = 8,
		},
	}
	model.Parent = raid.Folder
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	raid.Gnomes[model] = g
	raid.Count += 1
	task.spawn(runGnome, raid, g)
end

-- ── Raid director ────────────────────────────────────────────────────────

local function compose(raid: Raid, compute: number): { Config.GnomeKind }
	local budget = Config.RaidBudget(compute)
	local unlocked = {}
	local totalWeight = 0
	for _, kind in Config.GnomeKinds do
		if compute >= kind.UnlockCompute then
			table.insert(unlocked, kind)
		end
	end
	-- Only the newest few kinds turn up: the old guard retires as worse things arrive
	while #unlocked > Config.RaidKinds do
		table.remove(unlocked, 1)
	end
	local cheapest = math.huge
	for _, kind in unlocked do
		totalWeight += kind.Weight
		cheapest = math.min(cheapest, kind.Cost)
	end
	local list = {}
	local guard = 0
	while budget > 0 and #list < R.MaxAlive and guard < 500 do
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
	-- Big units lead the column
	table.sort(list, function(a, b)
		return a.Cost > b.Cost
	end)
	return list
end

local function launch(raid: Raid, compute: number)
	local list = compose(raid, compute)
	local c = center(raid)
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
	raid.Hooks.Notify("RAID! " .. table.concat(parts, ", "), "alert")

	raid.Spawning = #list
	raid.Hooks.Owner:SetAttribute("GnomesLeft", raid.Count + raid.Spawning)
	task.spawn(function()
		for i, kind in list do
			if not raid.Running then
				return
			end
			local a = angles[(i - 1) % squads + 1] + raid.Rng:NextNumber(-0.12, 0.12)
			local r = R.SpawnRadius + raid.Rng:NextNumber(-8, 8)
			local at = c + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
			raid.Spawning -= 1
			spawnGnome(raid, kind, at, compute)
			raid.Hooks.Owner:SetAttribute("GnomesLeft", raid.Count + raid.Spawning)
			task.wait(if Config.GnomeBase(kind) == "Tank" then 1.2 else 0.35)
		end
	end)
end

local function setState(raid: Raid, state: string)
	raid.State = state
	raid.Hooks.Owner:SetAttribute("RaidState", state)
end

local function direct(raid: Raid)
	local owner = raid.Hooks.Owner
	while raid.Running do
		task.wait(0.5)
		if not raid.Running then
			break
		end
		local compute = Config.ComputePower(raid.Hooks.GetRacks())
		owner:SetAttribute("Compute", compute)
		owner:SetAttribute("Threat", Config.ThreatLevel(compute))
		local now = os.clock()

		if raid.State == "Calm" then
			if compute <= 0 then
				raid.NextAt = nil
				owner:SetAttribute("RaidAt", 0)
			else
				if not raid.NextAt then
					raid.NextAt = now + (if raid.HadRaid then R.Interval else R.FirstDelay)
				end
				local remaining = (raid.NextAt :: number) - now
				owner:SetAttribute("RaidAt", Workspace:GetServerTimeNow() + remaining)
				if remaining <= R.WarningTime then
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
			if raid.Count <= 0 and raid.Spawning <= 0 then
				setState(raid, "Calm")
				raid.NextAt = now + R.Interval
				raid.Hooks.Notify("Raid over. The gnomes retreat... for now.", "good")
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
	}
	hooks.Owner:SetAttribute("RaidState", "Calm")
	hooks.Owner:SetAttribute("GnomesLeft", 0)
	task.spawn(direct, raid)
	return raid
end

-- Ends the raid, quietly handing every carried GPU back to its rack.
-- Studio testing: drop one gnome of a kind near the racks, as tough as `compute` makes it
function GnomeService.SpawnKind(raid: Raid, id: string, offset: Vector3, compute: number)
	for _, kind in Config.GnomeKinds do
		if kind.Id == id then
			spawnGnome(raid, kind, center(raid) + offset, compute)
		end
	end
end

function GnomeService.Stop(raid: Raid)
	raid.Running = false
	for _, g in raid.Gnomes do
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
	if g.Health <= 0 then
		kill(raid, g)
	end
end

function GnomeService.DamageArea(raid: Raid, at: Vector3, radius: number, amount: number)
	local hit = {}
	for _, g in raid.Gnomes do
		local reach = radius + (if Config.GnomeBase(g.Kind) == "Tank" then 5 else g.Kind.Scale)
		if (g.Root.Position - at).Magnitude <= reach then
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
