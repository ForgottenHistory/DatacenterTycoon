--!strict
-- The later turrets' own bodies. Each builder gets the static `model`, the
-- `head` (the part the client turns, drops or leaves alone, depending on the
-- turret's Base), the floor frame `base` (facing -Z) and the turret type, and
-- returns: the head's pivot height, the muzzle offset from the pivot, and how
-- far above the pivot the health bar floats.
--
-- A sub-model named "Spin" inside the head is turned by the client around its
-- own Y axis at its "Rate" (radians per second) while the turret is working.

local Config = require(game:GetService("ReplicatedStorage").Shared.Config)

local DARK = Color3.fromRGB(45, 47, 52)
local GUNMETAL = Color3.fromRGB(38, 40, 44)
local STEEL = Color3.fromRGB(125, 130, 140)
local BLACK = Color3.fromRGB(12, 12, 14)
local BRASS = Color3.fromRGB(205, 165, 80)
local WHITE = Color3.fromRGB(232, 234, 240)
local VERTICAL = CFrame.Angles(0, 0, math.rad(90))
local ALONG_Z = CFrame.Angles(0, math.rad(90), 0)
local METAL = Enum.Material.Metal
local NEON = Enum.Material.Neon
local GLASS = Enum.Material.Glass

local function part(parent: Instance, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	if shape then
		p.Shape = shape
	end
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CastShadow = false
	p.CanTouch = false
	p.CollisionGroup = "Turrets"
	p.Parent = parent
	return p
end

local function cylinder(parent: Instance, length: number, diameter: number, cf: CFrame, color: Color3, material: Enum.Material?): Part
	return part(parent, Vector3.new(length, diameter, diameter), cf, color, material, Enum.PartType.Cylinder)
end

local function ball(parent: Instance, diameter: number, cf: CFrame, color: Color3, material: Enum.Material?): Part
	return part(parent, Vector3.one * diameter, cf, color, material, Enum.PartType.Ball)
end

-- Blocks in a circle around `center`'s Y axis. Each block's Z points outward.
local function ring(parent: Instance, count: number, radius: number, size: Vector3, center: CFrame, color: Color3, material: Enum.Material?)
	for i = 1, count do
		part(parent, size, center * CFrame.Angles(0, i / count * math.pi * 2, 0) * CFrame.new(0, 0, radius), color, material)
	end
end

-- A closed band: blocks just long enough to meet their neighbours
local function band(parent: Instance, count: number, radius: number, thickness: number, center: CFrame, color: Color3, material: Enum.Material?)
	local chord = 2 * radius * math.tan(math.pi / count) + 0.02
	ring(parent, count, radius, Vector3.new(chord, thickness, thickness), center, color, material)
end

local function spinner(head: Model, center: CFrame, rate: number): Model
	local m = Instance.new("Model")
	m.Name = "Spin"
	m:SetAttribute("Rate", rate)
	local axis = part(m, Vector3.one * 0.2, center, DARK)
	axis.Name = "Axis"
	axis.Transparency = 1
	axis.CanQuery = false
	m.PrimaryPart = axis
	m.Parent = head
	return m
end

local function up(degrees: number): CFrame
	return CFrame.Angles(math.rad(degrees), 0, 0)
end

local function glow(p: BasePart, color: Color3, range: number)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = 1.5
	light.Parent = p
end

type Builder = (model: Model, head: Model, base: CFrame, t: Config.TurretType) -> (number, Vector3, number)

local Models: { [string]: Builder } = {}

-- Plasma Sentry: a caged reactor ball between two coil guns, on a tripod
Models.PlasmaSentry = function(model, head, base, t)
	local pivotY = 3.1
	for i = 0, 2 do
		part(model, Vector3.new(0.35, 2.9, 0.35), base * CFrame.Angles(0, i * math.pi * 2 / 3, 0) * CFrame.new(0, 1.75, 1.0) * up(-24), GUNMETAL, METAL)
	end
	cylinder(model, 2.0, 0.8, base * CFrame.new(0, 1.8, 0) * VERTICAL, DARK, METAL)
	cylinder(model, 0.3, 1.6, base * CFrame.new(0, 2.75, 0) * VERTICAL, STEEL, METAL)
	local hp = base * CFrame.new(0, pivotY, 0)
	local core = hp * CFrame.new(0, 0.7, 0.2)
	local orb = ball(head, 1.9, core, t.Color, NEON)
	glow(orb, t.Color, 14)
	band(head, 12, 1.15, 0.16, core, DARK, METAL)
	band(head, 12, 1.15, 0.16, core * CFrame.Angles(math.rad(90), 0, 0), DARK, METAL)
	band(head, 12, 1.15, 0.16, core * CFrame.Angles(0, 0, math.rad(90)), DARK, METAL)
	part(head, Vector3.new(3.4, 0.3, 0.5), core, GUNMETAL, METAL)
	for _, x in { -1.75, 1.75 } do
		part(head, Vector3.new(0.9, 1.1, 2.6), core * CFrame.new(x, 0, -0.1), GUNMETAL, METAL)
		part(head, Vector3.new(0.94, 0.14, 2.0), core * CFrame.new(x, 0.3, -0.1), t.Color, NEON)
		cylinder(head, 2.8, 0.5, core * CFrame.new(x, 0, -2.6) * ALONG_Z, STEEL, METAL)
		for _, z in { -1.8, -2.5, -3.2 } do
			cylinder(head, 0.14, 0.9, core * CFrame.new(x, 0, z) * ALONG_Z, t.Color, NEON)
		end
		ball(head, 0.55, core * CFrame.new(x, 0, -4.05), t.Color, NEON)
	end
	part(head, Vector3.new(0.2, 1.1, 1.2), core * CFrame.new(0, 1.35, 0.5) * up(-20), GUNMETAL, METAL)
	return pivotY, Vector3.new(0, 0.7, -3.9), 3.2
end

-- Chrono Sentry: a white lance through two counter-turning clock dials
Models.Chrono = function(model, head, base, t)
	local pivotY = 3.8
	cylinder(model, 0.5, 2.4, base * CFrame.new(0, 0.85, 0) * VERTICAL, BRASS, METAL)
	cylinder(model, 2.4, 0.9, base * CFrame.new(0, 2.2, 0) * VERTICAL, WHITE, METAL)
	cylinder(model, 0.25, 1.5, base * CFrame.new(0, 3.3, 0) * VERTICAL, BRASS, METAL)
	local hp = base * CFrame.new(0, pivotY, 0)
	part(head, Vector3.new(1.3, 1.5, 2.2), hp * CFrame.new(0, 0, 1.3), WHITE, METAL)
	part(head, Vector3.new(1.36, 0.18, 2.26), hp * CFrame.new(0, 0.45, 1.3), BRASS, METAL)
	part(head, Vector3.new(1.36, 0.18, 2.26), hp * CFrame.new(0, -0.45, 1.3), BRASS, METAL)
	cylinder(head, 7.4, 0.36, hp * CFrame.new(0, 0, -3.0) * ALONG_Z, WHITE, METAL)
	cylinder(head, 1.2, 0.6, hp * CFrame.new(0, 0, -0.3) * ALONG_Z, BRASS, METAL)
	for _, z in { -2.4, -4.2, -6.0 } do
		cylinder(head, 0.12, 0.7, hp * CFrame.new(0, 0, z) * ALONG_Z, t.Color, NEON)
	end
	local tip = ball(head, 0.65, hp * CFrame.new(0, 0, -6.9), t.Color, NEON)
	glow(tip, t.Color, 12)
	-- the dials face down the barrel
	local faceZ = CFrame.Angles(math.rad(90), 0, 0)
	local big = spinner(head, hp * CFrame.new(0, 0, -1.4) * faceZ, 0.7)
	band(big, 24, 2.9, 0.26, hp * CFrame.new(0, 0, -1.4) * faceZ, BRASS, METAL)
	ring(big, 12, 2.45, Vector3.new(0.22, 0.12, 0.7), hp * CFrame.new(0, 0, -1.4) * faceZ, t.Color, NEON)
	ring(big, 4, 1.5, Vector3.new(0.14, 0.12, 2.6), hp * CFrame.new(0, 0, -1.4) * faceZ, BRASS, METAL)
	local small = spinner(head, hp * CFrame.new(0, 0, -3.4) * faceZ, -1.5)
	band(small, 16, 1.6, 0.2, hp * CFrame.new(0, 0, -3.4) * faceZ, BRASS, METAL)
	ring(small, 8, 1.25, Vector3.new(0.18, 0.1, 0.5), hp * CFrame.new(0, 0, -3.4) * faceZ, t.Color, NEON)
	ring(small, 2, 0.75, Vector3.new(0.12, 0.1, 1.5), hp * CFrame.new(0, 0, -3.4) * faceZ, BRASS, METAL)
	return pivotY, Vector3.new(0, 0, -7.2), 3.6
end

-- Rail Turret: two long rails with a line of light between them, through a row of accelerator frames
Models.Rail = function(model, head, base, t)
	local pivotY = 2.9
	local plate = t.Body or Color3.fromRGB(70, 90, 140)
	for i = 0, 3 do
		local leg = base * CFrame.Angles(0, math.rad(45 + i * 90), 0)
		part(model, Vector3.new(0.5, 0.4, 2.8), leg * CFrame.new(0, 0.85, 2.4), GUNMETAL, METAL)
		part(model, Vector3.new(0.9, 0.3, 0.9), leg * CFrame.new(0, 0.75, 3.7), DARK, METAL)
	end
	cylinder(model, 0.6, 3.6, base * CFrame.new(0, 1.0, 0) * VERTICAL, DARK, METAL)
	for _, x in { -1.25, 1.25 } do
		part(model, Vector3.new(0.4, 2.0, 1.6), base * CFrame.new(x, 2.2, 0), plate, METAL)
	end
	local hp = base * CFrame.new(0, pivotY, 0)
	part(head, Vector3.new(1.9, 1.5, 2.4), hp * CFrame.new(0, 0, 0.8), plate, METAL)
	part(head, Vector3.new(0.5, 0.5, 1.4), hp * CFrame.new(0.6, 1.0, 0.6), GUNMETAL, METAL)
	for _, x in { -0.42, 0.42 } do
		part(head, Vector3.new(0.3, 0.55, 10.4), hp * CFrame.new(x, 0, -4.4), STEEL, METAL)
	end
	local beam = part(head, Vector3.new(0.22, 0.14, 10), hp * CFrame.new(0, 0, -4.4), t.Color, NEON)
	glow(beam, t.Color, 10)
	for i = 0, 5 do
		local z = -1.0 - i * 1.6
		local size = 1.9 - i * 0.12
		part(head, Vector3.new(size, 0.22, 0.35), hp * CFrame.new(0, size / 2 - 0.1, z), GUNMETAL, METAL)
		part(head, Vector3.new(size, 0.22, 0.35), hp * CFrame.new(0, -size / 2 + 0.1, z), GUNMETAL, METAL)
		part(head, Vector3.new(0.22, size, 0.35), hp * CFrame.new(size / 2 - 0.1, 0, z), GUNMETAL, METAL)
		part(head, Vector3.new(0.22, size, 0.35), hp * CFrame.new(-size / 2 + 0.1, 0, z), GUNMETAL, METAL)
		part(head, Vector3.new(0.3, 0.1, 0.2), hp * CFrame.new(0, size / 2 + 0.02, z), t.Color, NEON)
	end
	-- capacitor bank
	for row = 0, 1 do
		for _, x in { -0.6, 0, 0.6 } do
			local at = hp * CFrame.new(x, 0.1, 2.4 + row * 0.75)
			cylinder(head, 1.7, 0.55, at * VERTICAL, DARK, METAL)
			cylinder(head, 0.12, 0.45, at * CFrame.new(0, 0.9, 0) * VERTICAL, t.Color, NEON)
		end
	end
	return pivotY, Vector3.new(0, 0, -9.7), 2.8
end

-- Singularity Mortar: a fat tube pointed at the ceiling with a black hole hanging over its mouth
Models.Mortar = function(model, head, base, t)
	local pivotY = 2.3
	local plate = t.Body or Color3.fromRGB(70, 50, 110)
	cylinder(model, 0.7, 5.2, base * CFrame.new(0, 0.95, 0) * VERTICAL, DARK, METAL)
	for i = 0, 3 do
		local leg = base * CFrame.Angles(0, math.rad(45 + i * 90), 0)
		part(model, Vector3.new(0.5, 0.5, 1.6), leg * CFrame.new(0, 0.9, 2.9), GUNMETAL, METAL)
		cylinder(model, 0.9, 0.5, leg * CFrame.new(0, 0.75, 3.5) * VERTICAL, STEEL, METAL)
	end
	local hp = base * CFrame.new(0, pivotY, 0)
	for _, x in { -1.7, 1.7 } do
		part(head, Vector3.new(0.45, 2.0, 2.6), hp * CFrame.new(x, -0.1, 0), plate, METAL)
		cylinder(head, 0.5, 1.0, hp * CFrame.new(x, 0, 0), STEEL, METAL)
	end
	local tube = hp * up(62)
	cylinder(head, 4.6, 2.7, tube * CFrame.new(0, 0, -1.4) * ALONG_Z, plate, METAL)
	cylinder(head, 0.8, 3.0, tube * CFrame.new(0, 0, 0.9) * ALONG_Z, GUNMETAL, METAL)
	for _, z in { -0.4, -1.6, -2.8 } do
		cylinder(head, 0.2, 2.85, tube * CFrame.new(0, 0, z) * ALONG_Z, t.Color, NEON)
	end
	cylinder(head, 0.45, 3.1, tube * CFrame.new(0, 0, -3.7) * ALONG_Z, GUNMETAL, METAL)
	cylinder(head, 0.1, 2.3, tube * CFrame.new(0, 0, -3.95) * ALONG_Z, t.Color, NEON)
	-- the singularity
	local hole = tube * CFrame.new(0, 0, -6.4)
	local at = CFrame.new(hole.Position) * hp.Rotation
	local orb = ball(head, 1.9, at, BLACK)
	glow(orb, t.Color, 16)
	local shell = ball(head, 2.3, at, t.Color, Enum.Material.ForceField)
	shell.Transparency = 0.4
	local disc = at * CFrame.Angles(math.rad(18), 0, math.rad(8))
	local inner = spinner(head, disc, 2.6)
	ring(inner, 14, 1.9, Vector3.new(0.75, 0.08, 0.5), disc, t.Color, NEON)
	local outer = spinner(head, disc, 1.4)
	ring(outer, 18, 2.75, Vector3.new(0.7, 0.06, 0.35), disc, Color3.new(1, 1, 1):Lerp(t.Color, 0.4), NEON)
	return pivotY, hp:ToObjectSpace(at).Position, 8.2
end

-- Long Tom: a field gun three times too big, on split trails
Models.LongTom = function(model, head, base, t)
	local pivotY = 3.2
	local olive = t.Body or Color3.fromRGB(88, 96, 62)
	local shade = olive:Lerp(Color3.new(0, 0, 0), 0.3)
	for _, side in { -1, 1 } do
		local trail = base * CFrame.Angles(0, math.rad(side * 20), 0)
		part(model, Vector3.new(0.7, 0.7, 7.5), trail * CFrame.new(0, 1.2, 4.2) * up(7), olive, METAL)
		part(model, Vector3.new(2.0, 1.4, 0.3), trail * CFrame.new(0, 0.9, 8.0) * up(-20), shade, METAL)
		-- wheels
		cylinder(model, 0.8, 3.4, base * CFrame.new(side * 2.5, 2.3, 0.2), BLACK)
		cylinder(model, 0.86, 1.5, base * CFrame.new(side * 2.5, 2.3, 0.2), olive, METAL)
		cylinder(model, 0.95, 0.5, base * CFrame.new(side * 2.5, 2.3, 0.2), STEEL, METAL)
	end
	part(model, Vector3.new(4.4, 0.8, 1.6), base * CFrame.new(0, 2.3, 0.2), shade, METAL)
	part(model, Vector3.new(1.8, 1.2, 1.8), base * CFrame.new(0, 1.3, 0.2), shade, METAL)
	-- shells stood ready beside the trail
	for i = 0, 3 do
		local at = base * CFrame.new(3.3, 0, 2.2 + i * 0.8)
		cylinder(model, 1.7, 0.6, at * CFrame.new(0, 1.45, 0) * VERTICAL, BRASS, METAL)
		ball(model, 0.6, at * CFrame.new(0, 2.3, 0), t.Color, METAL)
	end
	local hp = base * CFrame.new(0, pivotY, 0)
	-- shield, split around the barrel
	for _, x in { -1.9, 1.9 } do
		part(head, Vector3.new(2.6, 3.6, 0.3), hp * CFrame.new(x, 0.5, -1.4) * up(-12), olive, METAL)
		part(head, Vector3.new(2.6, 0.9, 0.3), hp * CFrame.new(x, 2.5, -1.0) * up(-50), olive, METAL)
	end
	local gun = hp * up(20)
	part(head, Vector3.new(1.9, 1.8, 4.4), gun * CFrame.new(0, 0, -0.6), shade, METAL)
	part(head, Vector3.new(2.1, 2.1, 2.2), gun * CFrame.new(0, 0, 2.2), GUNMETAL, METAL)
	part(head, Vector3.new(0.3, 0.3, 1.4), gun * CFrame.new(1.2, 0.4, 2.8) * up(35), STEEL, METAL)
	cylinder(head, 5.5, 0.55, gun * CFrame.new(0, 1.15, -3.2) * ALONG_Z, STEEL, METAL)
	cylinder(head, 5.5, 0.55, gun * CFrame.new(0, -1.15, -3.2) * ALONG_Z, STEEL, METAL)
	cylinder(head, 6.0, 1.2, gun * CFrame.new(0, 0, -5.4) * ALONG_Z, GUNMETAL, METAL)
	cylinder(head, 6.0, 0.95, gun * CFrame.new(0, 0, -11.2) * ALONG_Z, GUNMETAL, METAL)
	cylinder(head, 5.0, 0.72, gun * CFrame.new(0, 0, -16.5) * ALONG_Z, GUNMETAL, METAL)
	for _, z in { -8.3, -14.1 } do
		cylinder(head, 0.35, 1.35, gun * CFrame.new(0, 0, z) * ALONG_Z, olive, METAL)
		cylinder(head, 0.12, 1.4, gun * CFrame.new(0, 0, z - 0.25) * ALONG_Z, t.Color, NEON)
	end
	-- muzzle brake
	part(head, Vector3.new(1.7, 1.0, 2.0), gun * CFrame.new(0, 0, -19.6), GUNMETAL, METAL)
	part(head, Vector3.new(1.76, 0.45, 0.5), gun * CFrame.new(0, 0, -19.2), BLACK)
	part(head, Vector3.new(1.76, 0.45, 0.5), gun * CFrame.new(0, 0, -20.1), BLACK)
	return pivotY, hp:ToObjectSpace(gun * CFrame.new(0, 0, -20.8)).Position, 5.2
end

-- Solar Flamer: a bowl of gold mirrors around a lens
Models.Solar = function(model, head, base, t)
	local pivotY = 3.4
	local gold = Color3.fromRGB(255, 205, 90)
	cylinder(model, 2.4, 1.0, base * CFrame.new(0, 1.8, 0) * VERTICAL, GUNMETAL, METAL)
	cylinder(model, 0.3, 1.7, base * CFrame.new(0, 2.9, 0) * VERTICAL, gold, METAL)
	local hp = base * CFrame.new(0, pivotY, 0)
	local f = hp * CFrame.new(0, 0.8, 0.3)
	for i = 0, 7 do
		local petal = f * CFrame.Angles(0, 0, i * math.pi / 4)
		local outer = part(head, Vector3.new(1.75, 1.9, 0.12), petal * CFrame.new(0, 2.15, -0.55) * up(-32), gold, METAL)
		outer.Reflectance = 0.45
		local inner = part(head, Vector3.new(0.95, 1.3, 0.12), petal * CFrame.new(0, 0.85, 0.05) * up(-14), gold, METAL)
		inner.Reflectance = 0.45
		part(head, Vector3.new(0.12, 2.9, 0.12), petal * CFrame.new(0, 1.5, 0.05) * up(-24), GUNMETAL, METAL)
	end
	cylinder(head, 1.0, 1.4, f * CFrame.new(0, 0, 0.7) * ALONG_Z, GUNMETAL, METAL)
	for i = 0, 3 do
		part(head, Vector3.new(1.9, 1.9, 0.1), f * CFrame.new(0, 0, 1.4 + i * 0.28), DARK, METAL)
	end
	cylinder(head, 2.4, 0.4, f * CFrame.new(0, 0, -1.2) * ALONG_Z, GUNMETAL, METAL)
	for i = 0, 2 do
		local strut = f * CFrame.Angles(0, 0, i * math.pi * 2 / 3)
		part(head, Vector3.new(0.1, 2.6, 0.1), strut * CFrame.new(0, 1.05, -1.5) * up(-52), STEEL, METAL)
	end
	local lens = ball(head, 1.0, f * CFrame.new(0, 0, -2.5), t.Color, NEON)
	glow(lens, t.Color, 16)
	return pivotY, Vector3.new(0, 0.8, -2.8), 4.2
end

-- Storm Coil: a lattice tower with three stacked rings under a ball of lightning
Models.Storm = function(model, head, base, t)
	local pivotY = 7.2
	local plate = t.Body or Color3.fromRGB(80, 60, 120)
	for i = 0, 3 do
		local leg = base * CFrame.Angles(0, math.rad(45 + i * 90), 0)
		part(model, Vector3.new(0.3, 5.6, 0.3), leg * CFrame.new(0, 3.2, 1.5) * up(-11), GUNMETAL, METAL)
		part(model, Vector3.new(0.2, 0.2, 2.0), leg * CFrame.new(0, 2.2, 0.9), GUNMETAL, METAL)
		part(model, Vector3.new(0.2, 0.2, 1.4), leg * CFrame.new(0, 4.2, 0.6), GUNMETAL, METAL)
	end
	cylinder(model, 5.2, 1.0, base * CFrame.new(0, 3.2, 0) * VERTICAL, Color3.fromRGB(184, 115, 51), METAL)
	for i = 0, 9 do
		cylinder(model, 0.14, 1.3, base * CFrame.new(0, 1.0 + i * 0.5, 0) * VERTICAL, DARK, METAL)
	end
	cylinder(model, 0.55, 4.6, base * CFrame.new(0, 5.2, 0) * VERTICAL, plate, METAL)
	cylinder(model, 0.5, 3.6, base * CFrame.new(0, 5.85, 0) * VERTICAL, plate, METAL)
	cylinder(model, 0.45, 2.6, base * CFrame.new(0, 6.4, 0) * VERTICAL, plate, METAL)
	for _, y in { 5.2, 5.85, 6.4 } do
		cylinder(model, 0.1, 1.2 + (6.4 - y) * 1.5 + 1.5, base * CFrame.new(0, y + 0.3, 0) * VERTICAL, t.Color, NEON)
	end
	local hp = base * CFrame.new(0, pivotY, 0)
	local orb = ball(head, 2.3, hp * CFrame.new(0, 0.6, 0), t.Color, NEON)
	glow(orb, t.Color, 20)
	for i = 0, 3 do
		local spike = hp * CFrame.new(0, 0.6, 0) * CFrame.Angles(0, math.rad(45 + i * 90), 0) * up(35)
		part(head, Vector3.new(0.14, 0.14, 2.4), spike * CFrame.new(0, 0, -1.9), STEEL, METAL)
		ball(head, 0.4, spike * CFrame.new(0, 0, -3.2), t.Color, NEON)
	end
	part(head, Vector3.new(0.14, 2.0, 0.14), hp * CFrame.new(0, 2.5, 0), STEEL, METAL)
	ball(head, 0.45, hp * CFrame.new(0, 3.6, 0), t.Color, NEON)
	local orbit = spinner(head, hp * CFrame.new(0, 0.6, 0), 3)
	for i = 0, 4 do
		ball(orbit, 0.35, hp * CFrame.new(0, 0.6, 0) * CFrame.Angles(0, i * math.pi * 2 / 5, 0) * CFrame.new(0, 0, 2.1), Color3.new(1, 1, 1), NEON)
	end
	return pivotY, Vector3.new(0, 0.6, 0), 4.2
end

-- Cryo Emitter: a coolant tank with a cluster of ice growing out of the top
Models.Cryo = function(model, head, base, t)
	local pivotY = 4.3
	local frost = Color3.fromRGB(205, 225, 240)
	cylinder(model, 2.3, 2.6, base * CFrame.new(0, 1.75, 0) * VERTICAL, frost, METAL)
	cylinder(model, 0.25, 2.8, base * CFrame.new(0, 1.2, 0) * VERTICAL, DARK, METAL)
	cylinder(model, 0.25, 2.8, base * CFrame.new(0, 2.3, 0) * VERTICAL, DARK, METAL)
	cylinder(model, 0.3, 3.2, base * CFrame.new(0, 3.0, 0) * VERTICAL, GUNMETAL, METAL)
	for i = 0, 3 do
		local pipe = base * CFrame.Angles(0, math.rad(45 + i * 90), 0) * CFrame.new(0, 0, 1.5)
		cylinder(model, 2.6, 0.3, pipe * CFrame.new(0, 1.9, 0) * VERTICAL, STEEL, METAL)
		ball(model, 0.45, pipe * CFrame.new(0, 3.2, 0), t.Color, NEON)
	end
	local hp = base * CFrame.new(0, pivotY, 0)
	local big = part(head, Vector3.new(1.2, 4.2, 1.2), hp * CFrame.new(0, 0.6, 0) * CFrame.Angles(0, math.rad(45), 0), t.Color, GLASS)
	big.Transparency = 0.3
	local core = part(head, Vector3.new(0.5, 3.6, 0.5), hp * CFrame.new(0, 0.6, 0) * CFrame.Angles(0, math.rad(45), 0), Color3.new(1, 1, 1), NEON)
	glow(core, t.Color, 14)
	for i = 0, 5 do
		local lean = 24 + (i % 3) * 9
		local height = 1.8 + (i % 2) * 1.0
		local shard = hp * CFrame.Angles(0, i * math.pi / 3 + 0.3, 0) * CFrame.new(0, -0.9, 0.55) * up(lean)
		local s = part(head, Vector3.new(0.55, height, 0.55), shard * CFrame.new(0, height / 2, 0) * CFrame.Angles(0, math.rad(45), 0), t.Color, if i % 2 == 0 then GLASS else NEON)
		s.Transparency = if i % 2 == 0 then 0.25 else 0.1
	end
	return pivotY, Vector3.new(0, 0.6, 0), 3.4
end

-- Absolute Zero: a frozen cube hanging in three turning rings over a crown of ice
Models.Zero = function(model, head, base, t)
	local pivotY = 6.2
	for i = 0, 5 do
		local height = 2.6 + (i % 3) * 0.8
		local shard = base * CFrame.Angles(0, i * math.pi / 3, 0) * CFrame.new(0, 0.6, 1.25) * up(16)
		local s = part(model, Vector3.new(0.8, height, 0.8), shard * CFrame.new(0, height / 2, 0) * CFrame.Angles(0, math.rad(45), 0), t.Color, GLASS)
		s.Transparency = 0.3
	end
	cylinder(model, 2.4, 0.9, base * CFrame.new(0, 1.8, 0) * VERTICAL, GUNMETAL, METAL)
	cylinder(model, 0.12, 1.3, base * CFrame.new(0, 2.9, 0) * VERTICAL, t.Color, NEON)
	local hp = base * CFrame.new(0, pivotY, 0)
	local tumble = CFrame.Angles(math.rad(35.26), 0, math.rad(45))
	local cube = part(head, Vector3.one * 1.8, hp * tumble, Color3.new(1, 1, 1), NEON)
	glow(cube, t.Color, 22)
	local shell = part(head, Vector3.one * 2.4, hp * tumble, t.Color, GLASS)
	shell.Transparency = 0.55
	local silver = Color3.fromRGB(200, 215, 230)
	local a = spinner(head, hp, 1.3)
	band(a, 20, 2.3, 0.2, hp, silver, METAL)
	ring(a, 4, 2.3, Vector3.new(0.3, 0.45, 0.3), hp, t.Color, NEON)
	local bAxis = hp * CFrame.Angles(math.rad(90), 0, 0)
	local b = spinner(head, bAxis, -0.9)
	band(b, 24, 2.8, 0.2, bAxis, silver, METAL)
	ring(b, 4, 2.8, Vector3.new(0.3, 0.45, 0.3), bAxis, t.Color, NEON)
	local cAxis = hp * CFrame.Angles(math.rad(55), 0, math.rad(90))
	local c = spinner(head, cAxis, 0.6)
	band(c, 28, 3.3, 0.2, cAxis, silver, METAL)
	ring(c, 6, 3.3, Vector3.new(0.3, 0.45, 0.3), cAxis, t.Color, NEON)
	return pivotY, Vector3.zero, 4.0
end

-- Tectonic Hammer: a block of rock on a cable in a four-legged gantry
Models.Quake = function(model, head, base, t)
	local pivotY = 3.5
	local fp = t.Footprint
	local leg = fp / 2 - 0.45
	for _, x in { -leg, leg } do
		for _, z in { -leg, leg } do
			part(model, Vector3.new(0.5, 9.4, 0.5), base * CFrame.new(x, 5.2, z), GUNMETAL, METAL)
			part(model, Vector3.new(0.9, 0.3, 0.9), base * CFrame.new(x, 0.7, z), DARK, METAL)
		end
		part(model, Vector3.new(0.4, 0.4, leg * 2), base * CFrame.new(x, 9.7, 0), GUNMETAL, METAL)
		part(model, Vector3.new(0.25, 0.25, leg * 2), base * CFrame.new(x, 6.5, 0), GUNMETAL, METAL)
	end
	for _, z in { -leg, leg } do
		part(model, Vector3.new(leg * 2, 0.4, 0.4), base * CFrame.new(0, 9.7, z), GUNMETAL, METAL)
		part(model, Vector3.new(leg * 2, 0.25, 0.25), base * CFrame.new(0, 6.5, z), GUNMETAL, METAL)
	end
	part(model, Vector3.new(leg * 2, 0.5, 1.4), base * CFrame.new(0, 9.9, 0), DARK, METAL)
	cylinder(model, 1.6, 1.1, base * CFrame.new(0, 10.5, 0), STEEL, METAL)
	part(model, Vector3.new(0.5, 0.5, 0.5), base * CFrame.new(1.0, 10.5, 0), t.Color, NEON)
	local floorRing = cylinder(model, 0.06, fp - 0.7, base * CFrame.new(0, 0.63, 0) * VERTICAL, t.Color, NEON)
	floorRing.CanCollide = false
	local anvil = cylinder(model, 0.14, 2.9, base * CFrame.new(0, 0.67, 0) * VERTICAL, Color3.fromRGB(70, 70, 75), Enum.Material.DiamondPlate)
	anvil.CanCollide = false
	local hp = base * CFrame.new(0, pivotY, 0)
	local rock = Color3.fromRGB(58, 48, 44)
	part(head, Vector3.new(2.5, 2.6, 2.5), hp * CFrame.new(0, 0.1, 0), rock, Enum.Material.Basalt)
	part(head, Vector3.new(2.9, 0.45, 2.9), hp * CFrame.new(0, -1.42, 0), STEEL, Enum.Material.DiamondPlate)
	part(head, Vector3.new(2.1, 0.4, 2.1), hp * CFrame.new(0, 1.55, 0), GUNMETAL, METAL)
	local seam = part(head, Vector3.new(2.56, 0.2, 2.56), hp * CFrame.new(0, 0.6, 0), t.Color, NEON)
	glow(seam, t.Color, 12)
	part(head, Vector3.new(2.56, 0.2, 2.56), hp * CFrame.new(0, -0.5, 0), t.Color, NEON)
	part(head, Vector3.new(0.2, 2.0, 2.56), hp * CFrame.new(0.5, 0.05, 0) * CFrame.Angles(0, 0, math.rad(24)), t.Color, NEON)
	part(head, Vector3.new(2.56, 1.6, 0.2), hp * CFrame.new(0, 0.1, -0.4) * CFrame.Angles(0, 0, math.rad(-30)), t.Color, NEON)
	part(head, Vector3.new(0.14, 6.6, 0.14), hp * CFrame.new(0, 5.0, 0), BLACK, METAL)
	return pivotY, Vector3.zero, 7.4
end

-- Judgement Array: three dishes on a mast under two turning halos
Models.Judgement = function(model, head, base, t)
	local pivotY = 6.2
	local white = t.Body or WHITE
	local gold = Color3.fromRGB(255, 215, 120)
	part(model, Vector3.new(3.4, 1.0, 3.4), base * CFrame.new(0, 1.1, 0), GUNMETAL, METAL)
	for i = 0, 3 do
		local fin = base * CFrame.Angles(0, i * math.pi / 2, 0)
		part(model, Vector3.new(0.3, 2.8, 1.6), fin * CFrame.new(0, 2.4, 1.3) * up(-24), white, METAL)
	end
	cylinder(model, 3.0, 1.5, base * CFrame.new(0, 3.0, 0) * VERTICAL, white, METAL)
	cylinder(model, 2.2, 1.0, base * CFrame.new(0, 5.2, 0) * VERTICAL, white, METAL)
	cylinder(model, 0.14, 1.7, base * CFrame.new(0, 4.4, 0) * VERTICAL, gold, NEON)
	local hp = base * CFrame.new(0, pivotY, 0)
	part(head, Vector3.new(1.4, 1.2, 1.4), hp, GUNMETAL, METAL)
	part(head, Vector3.new(8.4, 0.35, 0.35), hp * CFrame.new(0, -0.2, 0.4), GUNMETAL, METAL)
	local function dish(at: CFrame, diameter: number): CFrame
		local tilt = at * up(48)
		cylinder(head, 0.35, diameter, tilt * ALONG_Z, white, METAL)
		cylinder(head, 0.12, diameter * 0.86, tilt * CFrame.new(0, 0, -0.2) * ALONG_Z, white:Lerp(Color3.new(0, 0, 0), 0.35), METAL)
		cylinder(head, 0.1, diameter * 0.3, tilt * CFrame.new(0, 0, -0.24) * ALONG_Z, gold, NEON)
		cylinder(head, diameter * 0.5, 0.18, tilt * CFrame.new(0, 0, -diameter * 0.25) * ALONG_Z, GUNMETAL, METAL)
		ball(head, diameter * 0.13, tilt * CFrame.new(0, 0, -diameter * 0.5), t.Color, NEON)
		return tilt * CFrame.new(0, 0, -diameter * 0.5)
	end
	local focus = dish(hp * CFrame.new(0, 1.6, -0.6), 7)
	dish(hp * CFrame.new(-4.1, 0.6, 0.2), 3.2)
	dish(hp * CFrame.new(4.1, 0.6, 0.2), 3.2)
	-- spire and halos behind the main dish
	local spire = part(head, Vector3.new(0.35, 6.5, 0.35), hp * CFrame.new(0, 3.6, 2.2), gold, NEON)
	glow(spire, gold, 18)
	local low = spinner(head, hp * CFrame.new(0, 5.4, 2.2), 0.8)
	band(low, 24, 2.3, 0.22, hp * CFrame.new(0, 5.4, 2.2), gold, NEON)
	local high = spinner(head, hp * CFrame.new(0, 6.6, 2.2), -1.3)
	band(high, 16, 1.4, 0.18, hp * CFrame.new(0, 6.6, 2.2), Color3.new(1, 1, 1), NEON)
	ring(high, 4, 1.4, Vector3.new(0.25, 0.6, 0.25), hp * CFrame.new(0, 6.6, 2.2), gold, NEON)
	return pivotY, hp:ToObjectSpace(focus).Position, 7.6
end

-- Hardlight Bulwark: two projector pylons holding up a wall of light
Models.Bulwark = function(model, head, base, t)
	local pivotY = 3.6
	local reach = t.Footprint / 2 - 0.35
	for _, x in { -reach, reach } do
		part(model, Vector3.new(0.7, 7.4, 1.1), base * CFrame.new(x, 4.3, 0), GUNMETAL, METAL)
		part(model, Vector3.new(1.0, 0.5, 1.5), base * CFrame.new(x, 0.85, 0), DARK, METAL)
		part(model, Vector3.new(0.9, 0.4, 1.3), base * CFrame.new(x, 8.1, 0), DARK, METAL)
		for i = 0, 3 do
			local node = ball(model, 0.5, base * CFrame.new(x - math.sign(x) * 0.35, 1.9 + i * 1.7, 0), t.Color, NEON)
			node.CanCollide = false
		end
	end
	local wall = part(model, Vector3.new(reach * 2 - 0.7, 6.6, 0.3), base * CFrame.new(0, 4.4, 0), t.Color, Enum.Material.ForceField)
	wall.Transparency = 0.15
	local pane = part(model, Vector3.new(reach * 2 - 0.7, 6.6, 0.12), base * CFrame.new(0, 4.4, 0), t.Color, GLASS)
	pane.Transparency = 0.7
	pane.CanCollide = false
	for i = 0, 4 do
		local bar = part(model, Vector3.new(reach * 2 - 0.7, 0.07, 0.34), base * CFrame.new(0, 1.4 + i * 1.5, 0), t.Color, NEON)
		bar.Transparency = 0.25
		bar.CanCollide = false
	end
	part(model, Vector3.new(reach * 2 + 0.7, 0.3, 0.5), base * CFrame.new(0, 8.4, 0), GUNMETAL, METAL)
	local hp = base * CFrame.new(0, pivotY, 0)
	local gem = part(head, Vector3.one * 0.9, hp * CFrame.new(0, 5.8, 0) * CFrame.Angles(math.rad(35.26), 0, math.rad(45)), t.Color, NEON)
	glow(gem, t.Color, 16)
	return pivotY, Vector3.zero, 6.8
end

-- Aegis Monolith: a white obelisk with shards circling it and a crown above
Models.Aegis = function(model, head, base, t)
	local pivotY = 3.6
	local gold = Color3.fromRGB(255, 215, 120)
	local marble = Enum.Material.Marble
	part(model, Vector3.new(3.2, 0.6, 3.2), base * CFrame.new(0, 0.9, 0), DARK, METAL)
	part(model, Vector3.new(2.6, 5.0, 2.6), base * CFrame.new(0, 3.7, 0), WHITE, marble)
	part(model, Vector3.new(2.15, 4.2, 2.15), base * CFrame.new(0, 8.3, 0), WHITE, marble)
	part(model, Vector3.new(1.7, 3.4, 1.7), base * CFrame.new(0, 12.1, 0), WHITE, marble)
	for _, y in { 6.2, 10.4 } do
		local trim = part(model, Vector3.new(2.7, 0.14, 2.7), base * CFrame.new(0, y, 0), gold, NEON)
		trim.CanCollide = false
	end
	for i = 0, 3 do
		local face = base * CFrame.Angles(0, i * math.pi / 2, 0)
		for _, spec in { { 3.7, 1.31, 3.6 }, { 8.3, 1.085, 3.0 }, { 12.1, 0.86, 2.4 } } do
			local rune = part(model, Vector3.new(0.3, spec[3], 0.05), face * CFrame.new(0, spec[1], spec[2]), gold, NEON)
			rune.CanCollide = false
			local dash = part(model, Vector3.new(0.9, 0.12, 0.05), face * CFrame.new(0, spec[1] + spec[3] * 0.3, spec[2]), gold, NEON)
			dash.CanCollide = false
		end
	end
	local hp = base * CFrame.new(0, pivotY, 0)
	local cap = part(head, Vector3.one * 1.3, hp * CFrame.new(0, 11.3, 0) * CFrame.Angles(math.rad(35.26), 0, math.rad(45)), gold, NEON)
	glow(cap, gold, 24)
	local shards = spinner(head, hp * CFrame.new(0, 3.4, 0), 0.5)
	for i = 0, 5 do
		local at = hp * CFrame.new(0, 3.4 + (i % 2) * 1.6, 0) * CFrame.Angles(0, i * math.pi / 3, 0) * CFrame.new(0, 0, 3.0)
		local s = part(shards, Vector3.new(0.55, 2.0, 0.55), at * CFrame.Angles(math.rad(12), math.rad(45), 0), WHITE, marble)
		s.CanCollide = false
		part(shards, Vector3.new(0.6, 0.12, 0.6), at * CFrame.Angles(math.rad(12), math.rad(45), 0), gold, NEON)
	end
	local crown = spinner(head, hp * CFrame.new(0, 12.6, 0), -1.1)
	band(crown, 20, 1.7, 0.2, hp * CFrame.new(0, 12.6, 0), gold, NEON)
	ring(crown, 5, 1.7, Vector3.new(0.25, 0.9, 0.25), hp * CFrame.new(0, 12.9, 0), gold, NEON)
	return pivotY, Vector3.zero, 13.8
end

return Models
