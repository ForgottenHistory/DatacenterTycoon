--!nocheck
-- Studio command-bar / MCP script (not synced by Rojo).
-- Turns the imported Blender gnome models (Workspace.GnomeThief, GnomeSoldier,
-- GnomeBrute, GnomeTank: asset ids in assets/README.md) into rigged templates
-- at ServerStorage.GnomeRigs.<Kind>. Re-run it after re-importing a model.
--
-- Each mesh piece is named <Kind>_<Group>_<Piece>. Group primaries get Motor6D
-- joints (animated by client/GnomeAnimator); other pieces weld to their primary.
-- Template space: feet on y = 0, facing -Z, centred on x = z = 0.

local ServerStorage = game:GetService("ServerStorage")

local IRON = { 110, 110, 115, "Metal" }
local GUN = { 35, 35, 38, "Metal" }
local GLOW = { 255, 40, 30, "Neon" }
local BELT = { 35, 25, 20 }

local COLORS = {
	Thief = {
		LegL_Pants = { 90, 60, 40 }, LegR_Pants = { 90, 60, 40 }, LegL_Boot = { 60, 38, 25 }, LegR_Boot = { 60, 38, 25 },
		Torso_Coat = { 55, 90, 200 }, Torso_Belt = BELT, Torso_Buckle = { 230, 190, 60, "Metal" }, Torso_Sack = { 150, 115, 70, "Fabric" },
		Head_Skin = { 255, 200, 165 }, Head_Nose = { 240, 140, 130 }, Head_Eyes = { 250, 250, 250 }, Head_Pupils = { 20, 20, 20 },
		Head_Mask = { 25, 25, 30 }, Head_Brows = { 240, 240, 240 }, Head_Beard = { 245, 245, 245 }, Head_Hat = { 215, 35, 35 },
		ArmL_Sleeve = { 55, 90, 200 }, ArmR_Sleeve = { 55, 90, 200 }, ArmL_Hand = { 255, 200, 165 }, ArmR_Hand = { 255, 200, 165 },
	},
	Soldier = {
		LegL_Pants = { 60, 70, 45 }, LegR_Pants = { 60, 70, 45 }, LegL_Boot = { 25, 25, 25 }, LegR_Boot = { 25, 25, 25 },
		Torso_Coat = { 80, 100, 55 }, Torso_Belt = BELT, Torso_Buckle = { 160, 130, 60, "Metal" }, Torso_Pouches = { 95, 85, 55 },
		Head_Skin = { 235, 185, 150 }, Head_Nose = { 215, 110, 100 }, Head_Eyes = { 20, 20, 20 }, Head_Pupils = GLOW,
		Head_Brows = { 30, 30, 30 }, Head_Beard = { 170, 170, 170 }, Head_Hat = { 60, 75, 40 }, Head_Helmet = { 70, 85, 50 },
		ArmL_Sleeve = { 80, 100, 55 }, ArmR_Sleeve = { 80, 100, 55 }, ArmL_Hand = { 30, 30, 30 }, ArmR_Hand = { 30, 30, 30 },
		ArmR_Rifle = GUN,
	},
	Brute = {
		LegL_Pants = { 35, 30, 35 }, LegR_Pants = { 35, 30, 35 }, LegL_Boot = { 25, 25, 25 }, LegR_Boot = { 25, 25, 25 },
		Torso_Coat = { 55, 25, 60 }, Torso_Belt = BELT, Torso_Buckle = IRON,
		Head_Skin = { 190, 160, 140 }, Head_Nose = { 150, 70, 70 }, Head_Eyes = GLOW, Head_Brows = { 30, 30, 30 },
		Head_Beard = { 75, 65, 65 }, Head_Hat = { 120, 15, 20 }, Head_Spikes = IRON, Head_Fangs = { 240, 235, 215 },
		ArmL_Sleeve = { 55, 25, 60 }, ArmR_Sleeve = { 55, 25, 60 }, ArmL_Hand = { 30, 30, 30 }, ArmR_Hand = { 30, 30, 30 },
		ArmL_Pad = IRON, ArmR_Pad = IRON, ArmR_Mace = IRON,
	},
	Tank = {
		Hull_Body = { 55, 60, 45 }, Hull_Treads = { 28, 28, 30 }, Hull_Wheels = IRON, Hull_Trim = { 160, 20, 20 },
		Hull_Spikes = IRON, Hull_Lights = GLOW,
		Turret_Body = { 65, 72, 52 }, Turret_Trim = { 160, 20, 20 }, Turret_Hatch = IRON,
		Turret_CmdrSkin = { 190, 160, 140 }, Turret_CmdrNose = { 150, 70, 70 }, Turret_CmdrEyes = GLOW,
		Turret_CmdrBrows = { 30, 30, 30 }, Turret_CmdrBeard = { 75, 65, 65 }, Turret_CmdrHat = { 20, 20, 24 },
		Turret_CmdrBand = { 160, 20, 20 }, Turret_CmdrArms = { 20, 20, 24 },
		Barrel_Tube = GUN, Barrel_Brake = IRON,
	},
}

local PRIMARY = {
	Torso = "Torso_Coat", Head = "Head_Skin", ArmL = "ArmL_Sleeve", ArmR = "ArmR_Sleeve",
	LegL = "LegL_Pants", LegR = "LegR_Pants", Hull = "Hull_Body", Turret = "Turret_Body", Barrel = "Barrel_Tube",
}

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function collect(src: Instance, kind: string): { [string]: MeshPart }
	local parts = {}
	for _, d in src:GetDescendants() do
		if d:IsA("MeshPart") then
			local piece = d.Name:gsub("_Node$", ""):gsub("%.%d+$", ""):gsub("^" .. kind .. "_", "")
			parts[piece] = d
		end
	end
	return parts
end

local function joint(name: string, p0: BasePart, p1: BasePart, at: Vector3)
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = p0
	m.Part1 = p1
	m.C0 = p0.CFrame:Inverse() * CFrame.new(at)
	m.C1 = p1.CFrame:Inverse() * CFrame.new(at)
	m.Parent = p0
end

local function attach(part: BasePart, name: string, at: Vector3)
	local a = Instance.new("Attachment")
	a.Name = name
	a.WorldPosition = at
	a.Parent = part
end

local function build(kind: string, src: Model): Model
	local parts = collect(src, kind)
	local colors = COLORS[kind]
	for piece in colors do
		assert(parts[piece], `{kind}: missing piece {piece}`)
	end
	local tank = kind == "Tank"

	-- Work out the model's own frame from features: nose (or barrel) is forward
	local fwd = if tank
		then flat(parts.Barrel_Brake.Position - parts.Hull_Body.Position)
		else flat(parts.Head_Nose.Position - parts.Head_Skin.Position)
	local centerPart = if tank then parts.Hull_Body else parts.Torso_Coat
	local minY = math.huge
	for _, p in parts do
		minY = math.min(minY, p.Position.Y - p.Size.Y / 2)
	end
	local base = Vector3.new(centerPart.Position.X, minY, centerPart.Position.Z)
	local frame = CFrame.lookAt(base, base + fwd.Unit)

	local rig = Instance.new("Model")
	rig.Name = kind
	for piece, p in parts do
		p.Parent = rig
		p.Name = piece
		p.CFrame = frame:ToObjectSpace(p.CFrame)
		p.Anchored = false
		p.CanCollide = false
		p.CanTouch = false
		p.CanQuery = true
		p.Massless = true
		p.CastShadow = false
		p.CollisionGroup = "Gnomes"
		local c = colors[piece]
		if c then
			p.Color = Color3.fromRGB(c[1], c[2], c[3])
			p.Material = if c[4] then Enum.Material[c[4]] else Enum.Material.SmoothPlastic
		end
	end

	local rootSize = if tank then Vector3.new(8, 3, 11) else Vector3.new(1.6, 2, 1.4)
	local hipHeight = if tank then 0.35 else 1.0
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = rootSize
	root.CFrame = CFrame.new(0, hipHeight + rootSize.Y / 2, 0)
	root.Transparency = 1
	root.CanCollide = true
	root.CanTouch = false
	root.CollisionGroup = "Gnomes"
	root.Parent = rig
	rig.PrimaryPart = root
	rig:SetAttribute("HipHeight", hipHeight)

	-- Weld the secondary pieces to their group's primary
	for piece, p in parts do
		local group = piece:match("^(%a+)_")
		local primary = parts[PRIMARY[group]]
		if primary and primary ~= p then
			local w = Instance.new("WeldConstraint")
			w.Part0 = primary
			w.Part1 = p
			w.Parent = p
		end
	end

	if tank then
		local hull, turret, barrel, brake = parts.Hull_Body, parts.Turret_Body, parts.Barrel_Tube, parts.Barrel_Brake
		joint("Hull", root, hull, Vector3.new(0, hull.Position.Y, 0))
		joint("Turret", hull, turret, Vector3.new(turret.Position.X, turret.Position.Y - turret.Size.Y / 2, turret.Position.Z))
		joint("Barrel", turret, barrel, Vector3.new(barrel.Position.X, barrel.Position.Y, barrel.Position.Z + barrel.Size.Z / 2))
		attach(brake, "Muzzle", Vector3.new(brake.Position.X, brake.Position.Y, brake.Position.Z - brake.Size.Z / 2))
	else
		local torso, head = parts.Torso_Coat, parts.Head_Skin
		local hipY = parts.LegL_Pants.Position.Y + parts.LegL_Pants.Size.Y / 2
		joint("Root", root, torso, Vector3.new(0, hipY, 0))
		joint("Neck", torso, head, Vector3.new(head.Position.X, head.Position.Y - head.Size.Y * 0.4, head.Position.Z))
		for _, side in { "L", "R" } do
			local arm, leg = parts["Arm" .. side .. "_Sleeve"], parts["Leg" .. side .. "_Pants"]
			joint(if side == "L" then "LeftShoulder" else "RightShoulder", torso, arm, Vector3.new(arm.Position.X, arm.Position.Y + arm.Size.Y / 2 - 0.12, arm.Position.Z))
			joint(if side == "L" then "LeftHip" else "RightHip", root, leg, Vector3.new(leg.Position.X, leg.Position.Y + leg.Size.Y / 2, leg.Position.Z))
		end
		local rifle = parts.ArmR_Rifle
		if rifle then
			attach(rifle, "Muzzle", Vector3.new(rifle.Position.X, rifle.Position.Y + 0.05, rifle.Position.Z - rifle.Size.Z / 2))
		else
			attach(parts.ArmR_Hand, "Muzzle", parts.ArmR_Hand.Position)
		end
	end
	return rig
end

local folder = ServerStorage:FindFirstChild("GnomeRigs") or Instance.new("Folder")
folder.Name = "GnomeRigs"
folder.Parent = ServerStorage

local report = {}
for _, kind in { "Thief", "Soldier", "Brute", "Tank" } do
	local src = workspace:FindFirstChild("Gnome" .. kind)
	if src then
		local rig = build(kind, src)
		local old = folder:FindFirstChild(kind)
		if old then
			old:Destroy()
		end
		rig.Parent = folder
		src:Destroy()
		local _, size = rig:GetBoundingBox()
		table.insert(report, `{kind}: {#rig:GetChildren()} parts, {size}`)
	else
		table.insert(report, `{kind}: not found in Workspace, skipped`)
	end
end
game:GetService("ChangeHistoryService"):SetWaypoint("Build gnome rigs")
return table.concat(report, "\n")
