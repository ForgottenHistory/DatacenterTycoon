--!strict
-- What a prestige level looks like on a player. Every level adds one more
-- thing to wear (Config.Prestige), all of it built here from plain parts and
-- welded onto the character, so everyone on the server sees it. The pieces
-- that move hang from joints named Spin and Flap, which client/Prestige turns.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local PrestigeService = {}

local GEAR = "PrestigeGear"
local GOLD = Color3.fromRGB(255, 200, 40)
local DARK = Color3.fromRGB(24, 26, 32)
local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X" }

local function piece(gear: Model, anchor: BasePart, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?): Part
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
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.CastShadow = false
	p.CFrame = cf
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = anchor
	weld.Part1 = p
	weld.Parent = p
	p.Parent = gear
	return p
end

-- An unseen part that the client turns; whatever is welded to it goes round with it
local function joint(name: string, gear: Model, anchor: BasePart, pivot: CFrame, attributes: { [string]: any }): Part
	local hub = Instance.new("Part")
	hub.Name = name .. "Hub"
	hub.Size = Vector3.one * 0.2
	hub.Transparency = 1
	hub.CanCollide = false
	hub.CanQuery = false
	hub.CanTouch = false
	hub.Massless = true
	hub.CFrame = pivot
	local motor = Instance.new("Motor6D")
	motor.Name = name
	motor.Part0 = anchor
	motor.Part1 = hub
	motor.C0 = anchor.CFrame:ToObjectSpace(pivot)
	for key, value in attributes do
		motor:SetAttribute(key, value)
	end
	motor.Parent = hub
	hub.Parent = gear
	return hub
end

local function bar(gear: Model, anchor: BasePart, from: Vector3, to: Vector3, thick: number, color: Color3, material: Enum.Material?): Part
	return piece(gear, anchor, Vector3.new(thick, thick, (to - from).Magnitude), CFrame.lookAt((from + to) / 2, to), color, material)
end

-- 1: a title over your head, with a star for every level
local function nameplate(gear: Model, head: BasePart, level: number, lift: number)
	local info = Config.Prestige[level]
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "Nameplate"
	billboard.Size = UDim2.fromOffset(260, 38)
	billboard.StudsOffset = Vector3.new(0, 2.4 + lift, 0)
	billboard.MaxDistance = 140
	billboard.Adornee = head
	local stars = Instance.new("TextLabel")
	stars.Size = UDim2.new(1, 0, 0, 16)
	stars.BackgroundTransparency = 1
	stars.Font = Enum.Font.GothamBold
	stars.TextSize = 14
	stars.TextColor3 = GOLD
	stars.TextStrokeTransparency = 0.4
	stars.Text = string.rep("★", level)
	stars.Parent = billboard
	local title = Instance.new("TextLabel")
	title.Position = UDim2.fromOffset(0, 16)
	title.Size = UDim2.new(1, 0, 0, 20)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBlack
	title.TextSize = 16
	title.TextColor3 = info.Color
	title.TextStrokeTransparency = 0.3
	title.Text = `{ROMAN[level]} · {string.upper(info.Name)}`
	title.Parent = billboard
	billboard.Parent = gear
end

-- 2: a ribbon of light where you have just walked
local function trail(gear: Model, root: BasePart, color: Color3)
	local left = Instance.new("Attachment")
	left.Position = Vector3.new(-0.9, -2.7, 0)
	left.Parent = root
	local right = Instance.new("Attachment")
	right.Position = Vector3.new(0.9, -2.7, 0)
	right.Parent = root
	local ribbon = Instance.new("Trail")
	ribbon.Attachment0 = left
	ribbon.Attachment1 = right
	ribbon.Color = ColorSequence.new(color, Color3.new(1, 1, 1))
	ribbon.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 1) })
	ribbon.Lifetime = 1.3
	ribbon.LightEmission = 1
	ribbon.MinLength = 0.1
	ribbon.Parent = gear
	-- the attachments live on the character, so they go when the gear does
	gear.Destroying:Connect(function()
		left:Destroy()
		right:Destroy()
	end)
end

-- 4: a ring of light turning above your head
local function halo(gear: Model, head: BasePart, lift: number)
	local centre = head.CFrame * CFrame.new(0, 1.35 + lift, 0)
	local hub = joint("Spin", gear, head, centre, { Axis = Vector3.yAxis, Rate = 1.2 })
	local n = 14
	for i = 1, n do
		local a = i / n * math.pi * 2
		local at = centre * CFrame.new(math.cos(a) * 0.85, 0, math.sin(a) * 0.85) * CFrame.Angles(0, -a, 0)
		piece(gear, hub, Vector3.new(0.14, 0.14, 0.42), at, Color3.fromRGB(255, 240, 170), Enum.Material.Neon)
	end
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 240, 170)
	light.Range = 8
	light.Brightness = 0.8
	light.Parent = hub
end

-- 5: three of the best cards there are, in orbit
local function orbit(gear: Model, root: BasePart)
	local hub = joint("Spin", gear, root, root.CFrame, { Axis = Vector3.yAxis, Rate = 1.7 })
	local cards = { Config.Gpus[#Config.Gpus], Config.Gpus[#Config.Gpus - 1], Config.Gpus[#Config.Gpus - 2] }
	for i, gpu in cards do
		local a = i / #cards * math.pi * 2
		local at = root.CFrame * CFrame.new(math.cos(a) * 3.1, 0.6 + (i - 2) * 0.9, math.sin(a) * 3.1) * CFrame.Angles(0.3, -a, 0.25)
		piece(gear, hub, Vector3.new(1.1, 0.26, 0.8), at, DARK, Enum.Material.Metal)
		piece(gear, hub, Vector3.new(0.95, 0.08, 0.1), at * CFrame.new(0, 0.1, 0.38), gpu.Color, Enum.Material.Neon)
		local fan = piece(gear, hub, Vector3.new(0.05, 0.5, 0.5), at * CFrame.new(0, 0.14, -0.05) * CFrame.Angles(0, 0, math.rad(90)), gpu.Color, Enum.Material.Neon, Enum.PartType.Cylinder)
		fan.Transparency = 0.3
	end
end

-- 6: one of them, kept
local function jar(gear: Model, torso: BasePart)
	local at = torso.CFrame * CFrame.new(0, 0.25, 0.95)
	local glass = piece(gear, torso, Vector3.new(1.5, 1.15, 1.15), at * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(190, 235, 255), Enum.Material.Glass, Enum.PartType.Cylinder)
	glass.Transparency = 0.6
	piece(gear, torso, Vector3.new(0.18, 1.2, 1.2), at * CFrame.new(0, 0.82, 0) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(150, 110, 60), Enum.Material.Wood, Enum.PartType.Cylinder)
	for _, x in { -0.45, 0.45 } do
		piece(gear, torso, Vector3.new(0.12, 1, 0.12), at * CFrame.new(x, 0.1, -0.55), Color3.fromRGB(90, 60, 30))
	end
	-- a very small, very angry gnome
	local g = at * CFrame.new(0, -0.3, 0) * CFrame.Angles(0, math.pi, 0)
	local function ball(size: Vector3, offset: CFrame, color: Color3)
		local p = piece(gear, torso, size, g * offset, color)
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = p
	end
	ball(Vector3.new(0.5, 0.48, 0.48), CFrame.new(0, 0.1, 0), Color3.fromRGB(255, 205, 170))
	ball(Vector3.new(0.17, 0.17, 0.17), CFrame.new(0, 0.06, -0.25), Color3.fromRGB(240, 150, 140))
	ball(Vector3.new(0.46, 0.42, 0.3), CFrame.new(0, -0.12, -0.14), Color3.fromRGB(245, 245, 245))
	for _, x in { -0.1, 0.1 } do
		ball(Vector3.new(0.07, 0.09, 0.05), CFrame.new(x, 0.17, -0.22), Color3.fromRGB(15, 15, 15))
	end
	for i, w in { 0.56, 0.42, 0.28, 0.14 } do
		piece(gear, torso, Vector3.new(0.14, w, w), g * CFrame.new(0, 0.3 + (i - 1) * 0.13, 0) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(220, 40, 40), nil, Enum.PartType.Cylinder)
	end
end

-- 7: the Matrix leaks out of you
local function aura(gear: Model, root: BasePart, color: Color3)
	local source = piece(gear, root, Vector3.new(3, 0.2, 3), root.CFrame * CFrame.new(0, -2.6, 0), color)
	source.Transparency = 1
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	emitter.Color = ColorSequence.new(color)
	emitter.LightEmission = 1
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0.05) })
	emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	emitter.Lifetime = NumberRange.new(1.2, 2)
	emitter.Speed = NumberRange.new(2.5, 4)
	emitter.Rate = 16
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.SpreadAngle = Vector2.new(6, 6)
	emitter.Parent = source
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 12
	light.Brightness = 1
	light.Parent = source
end

-- 8: a crown
local function crown(gear: Model, head: BasePart)
	local at = head.CFrame * CFrame.new(0, 0.78, 0)
	piece(gear, head, Vector3.new(0.34, 1.35, 1.35), at * CFrame.Angles(0, 0, math.rad(90)), GOLD, Enum.Material.Metal, Enum.PartType.Cylinder)
	for i = 1, 6 do
		local a = i / 6 * math.pi * 2
		local spike = at * CFrame.new(math.cos(a) * 0.58, 0.36, math.sin(a) * 0.58)
		piece(gear, head, Vector3.new(0.2, 0.46, 0.2), spike, GOLD, Enum.Material.Metal)
		piece(gear, head, Vector3.one * 0.2, spike * CFrame.new(0, 0.3, 0), if i % 2 == 0 then Color3.fromRGB(255, 60, 80) else Color3.fromRGB(80, 220, 255), Enum.Material.Neon, Enum.PartType.Ball)
	end
end

-- 9: wings, off something you shot down
local function wings(gear: Model, torso: BasePart, color: Color3)
	local base = torso.CFrame
	local function world(v: Vector3): Vector3
		return base:PointToWorldSpace(v)
	end
	for _, side in { -1, 1 } do
		local shoulder = Vector3.new(side * 0.45, 0.55, 0.55)
		local elbow = Vector3.new(side * 2.3, 1.5, 0.9)
		local tip = Vector3.new(side * 4.3, 1.1, 1.5)
		local hub = joint("Flap", gear, torso, base * CFrame.new(shoulder), { Side = side, Amp = 0.32, Rate = 3.2 })
		bar(gear, hub, world(shoulder), world(elbow), 0.16, DARK)
		bar(gear, hub, world(elbow), world(tip), 0.12, DARK)
		-- membrane hanging from each bone, flat against your back
		local inner = piece(gear, hub, Vector3.new(1.9, 2.1, 0.06), base * CFrame.new(side * 1.4, 0.05, 0.8) * CFrame.Angles(0, side * -0.2, side * 0.45), Color3.fromRGB(70, 12, 14))
		local outer = piece(gear, hub, Vector3.new(2.1, 1.7, 0.06), base * CFrame.new(side * 3.3, 0.5, 1.25) * CFrame.Angles(0, side * -0.3, side * -0.2), Color3.fromRGB(70, 12, 14))
		inner.Transparency = 0.1
		outer.Transparency = 0.1
		for _, x in { 1.2, 2.3, 3.4 } do
			bar(gear, hub, world(Vector3.new(side * x, 1.3, 0.95)), world(Vector3.new(side * (x + 0.2), -0.3, 1.45)), 0.07, color, Enum.Material.Neon)
		end
	end
end

-- 10: you are made of it
local function living(gear: Model, character: Model, color: Color3)
	local glow = Instance.new("Highlight")
	glow.Adornee = character
	glow.FillColor = Color3.fromRGB(60, 255, 130) -- Matrix green inside, the level's white round the edge
	glow.FillTransparency = 0.6
	glow.OutlineColor = Color3.new(1, 1, 1)
	glow.OutlineTransparency = 0
	glow.DepthMode = Enum.HighlightDepthMode.Occluded
	glow.Parent = gear
end

-- Puts everything a level has earned onto a character (and takes off what was there)
function PrestigeService.Dress(character: Model, level: number)
	local old = character:FindFirstChild(GEAR)
	if old then
		old:Destroy()
	end
	level = math.clamp(math.floor(level), 0, #Config.Prestige)
	local head = character:FindFirstChild("Head")
	local root = character:FindFirstChild("HumanoidRootPart")
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
	if level < 1 or not (head and head:IsA("BasePart")) or not (root and root:IsA("BasePart")) or not (torso and torso:IsA("BasePart")) then
		return
	end
	local gear = Instance.new("Model")
	gear.Name = GEAR
	local color = Config.Prestige[level].Color
	local lift = if level >= 8 then 0.55 else 0 -- the halo and the title make room for the crown
	nameplate(gear, head, level, (if level >= 4 then 0.7 else 0) + lift)
	if level >= 2 then
		trail(gear, root, color)
	end
	if level >= 4 then
		halo(gear, head, lift)
	end
	if level >= 5 then
		orbit(gear, root)
	end
	if level >= 6 then
		jar(gear, torso)
	end
	if level >= 7 then
		aura(gear, root, color)
	end
	if level >= 8 then
		crown(gear, head)
	end
	if level >= 9 then
		wings(gear, torso, color)
	end
	if level >= 10 then
		living(gear, character, color)
	end
	CollectionService:AddTag(gear, GEAR)
	gear.Parent = character
end

-- 3: your guns are gold from here on
function PrestigeService.Gild(tool: Tool, level: number)
	if level < 3 then
		return
	end
	for _, d in tool:GetDescendants() do
		if d:IsA("BasePart") and d.Material ~= Enum.Material.Neon and d.Material ~= Enum.Material.ForceField then
			d.Color = GOLD
			d.Material = Enum.Material.Metal
			d.Reflectance = 0.25
		end
	end
end

return PrestigeService
