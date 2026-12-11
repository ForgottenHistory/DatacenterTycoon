--!strict
-- Floor-standing defense turrets: builds their models, handles placing,
-- upgrading and selling, and runs their targeting and firing against the
-- current gnome raid. Turrets can be knocked offline by gnome fire; they
-- repair themselves when the raid ends.

local CollectionService = game:GetService("CollectionService")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local GnomeService = require(script.Parent.GnomeService)
local PlotService = require(script.Parent.PlotService)
local TurretModels = require(script.Parent.TurretModels)

local D = Config.Defense
local GROUND_Y = 1

pcall(function()
	PhysicsService:RegisterCollisionGroup("Turrets")
end)
-- Gnomes walk through turrets, so you can't wall your racks in
PhysicsService:CollisionGroupSetCollidable("Turrets", "Gnomes", false)

export type Turret = {
	Id: string,
	Type: Config.TurretType,
	Record: Config.TurretRecord,
	Model: Model,
	Position: Vector3, -- turret head, world space
	Health: number,
	MaxHealth: number,
	Disabled: boolean,
	NextShot: number,
	Bar: Frame,
	Label: TextLabel,
	Light: BasePart,
	Flaming: boolean,
	LastAim: Vector3?,
	Operator: Player?, -- the player at its controls
	AimPoint: Vector3?, -- where they are pointing
	Trigger: boolean, -- and whether they are holding fire
}

export type Defense = {
	Owner: Player,
	Origin: CFrame,
	Folder: Folder,
	Records: { Config.TurretRecord },
	Turrets: { [string]: Turret },
	NextId: number,
	Raid: GnomeService.Raid?,
	Fx: (kind: string, ...any) -> (),
	Running: boolean,
	PowerFactor: number, -- 1 with enough power; below that every turret fires slower
	Operators: { [Player]: Turret }, -- who is at the controls of what
	-- Crew skills (Main keeps these up to date)
	Buff: { Damage: number, Rate: number, Range: number, Armor: number, Draw: number },
	OverclockUntil: number, -- os.clock(): every turret fires double until then
}

local TurretService = {}

-- ── Models ───────────────────────────────────────────────────────────────

local DARK = Color3.fromRGB(45, 47, 52)
local GUNMETAL = Color3.fromRGB(38, 40, 44)
local OLIVE = Color3.fromRGB(95, 110, 65)
local COPPER = Color3.fromRGB(184, 115, 51)
local TANK_RED = Color3.fromRGB(200, 60, 30)
local POWER_ORANGE = Color3.fromRGB(255, 140, 40)
local VERTICAL = CFrame.Angles(0, 0, math.rad(90))
local ALONG_Z = CFrame.Angles(0, math.rad(90), 0)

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

-- Builds the turret at `base` (floor level, facing -Z). Returns the model,
-- its status light, and the head's pivot height.
local function buildModel(t: Config.TurretType, level: number, base: CFrame): (Model, BasePart, number, number?)
	local model = Instance.new("Model")
	model.Name = t.Name
	local fp = t.Footprint
	-- The later models are the same machines in their own plating
	local body = t.Body
	local OLIVE = body or OLIVE
	local COPPER = body or COPPER
	local TANK_RED = body or TANK_RED
	local GUNMETAL = if body then body:Lerp(Color3.new(0, 0, 0), 0.5) else GUNMETAL
	local WHITE = body or Color3.fromRGB(225, 228, 235)

	-- Plinth with level chevrons and a status light
	cylinder(model, 0.6, fp - 0.3, base * CFrame.new(0, 0.3, 0) * VERTICAL, DARK, Enum.Material.Metal)
	for i = 1, level do
		local stripe = part(model, Vector3.new(0.9, 0.08, 0.25), base * CFrame.new(-0.6 + (i - 1) * 0.6, 0.62, fp / 2 - 0.55), t.Color, Enum.Material.Neon)
		stripe.CanCollide = false
	end
	local light = part(model, Vector3.new(0.5, 0.25, 0.1), base * CFrame.new(0, 0.32, -(fp / 2 - 0.12)), Color3.fromRGB(60, 255, 110), Enum.Material.Neon)
	light.Name = "Light"
	light.CanCollide = false

	-- Junction box at the back: the power cable from the breaker plugs in here
	local boxZ = (fp - 0.3) / 2 - 0.45
	local box = part(model, Vector3.new(0.9, 0.6, 0.6), base * CFrame.new(0, 0.9, boxZ), GUNMETAL, Enum.Material.Metal)
	box.Name = "Port_Power"
	box.CanCollide = false
	local socket = part(model, Vector3.new(0.45, 0.3, 0.06), base * CFrame.new(0, 0.9, boxZ + 0.31), POWER_ORANGE, Enum.Material.Neon)
	socket.Name = "Socket"
	socket.CanCollide = false
	socket.CanQuery = false
	local plug = Instance.new("Attachment")
	plug.Name = "Plug"
	plug.CFrame = CFrame.new(0, 0, 0.34) * CFrame.Angles(0, -math.pi / 2, 0) -- X axis out the back
	plug.Parent = box

	local kind = Config.TurretBase(t)
	local head = Instance.new("Model")
	head.Name = "Head"
	local pivotY: number
	-- The later turrets have bodies of their own; only how they behave comes from their Base
	local unique = TurretModels[t.Id]
	local ownMuzzle: Vector3?, top: number? = nil, nil
	if unique then
		pivotY, ownMuzzle, top = unique(model, head, base, t)
	elseif kind == "Sentry" then
		pivotY = 2.3
		cylinder(model, 1.7, 1, base * CFrame.new(0, 1.45, 0) * VERTICAL, GUNMETAL, Enum.Material.Metal)
		local hp = base * CFrame.new(0, pivotY, 0)
		part(head, Vector3.new(1.4, 1.1, 1.8), hp * CFrame.new(0, 0.3, 0), GUNMETAL, Enum.Material.Metal)
		part(head, Vector3.new(1.42, 0.16, 1), hp * CFrame.new(0, 0.86, 0.1), t.Color, Enum.Material.Neon)
		for _, x in { -0.3, 0.3 } do
			cylinder(head, 1.9, 0.26, hp * CFrame.new(x, 0.3, -1.7) * ALONG_Z, Color3.fromRGB(70, 70, 75), Enum.Material.Metal)
		end
		part(head, Vector3.new(0.6, 0.8, 0.9), hp * CFrame.new(0.95, 0.15, 0.2), OLIVE)
	elseif kind == "Flamer" then
		pivotY = 2.1
		cylinder(model, 1.5, 1.1, base * CFrame.new(0, 1.35, 0) * VERTICAL, GUNMETAL, Enum.Material.Metal)
		local hp = base * CFrame.new(0, pivotY, 0)
		cylinder(head, 1.7, 1.25, hp * CFrame.new(0, 0.6, 0.65) * VERTICAL, TANK_RED, Enum.Material.Metal)
		cylinder(head, 0.2, 1.3, hp * CFrame.new(0, 1.45, 0.65) * VERTICAL, Color3.fromRGB(230, 190, 60))
		cylinder(head, 1.9, 0.5, hp * CFrame.new(0, 0.25, -0.6) * ALONG_Z, GUNMETAL, Enum.Material.Metal)
		cylinder(head, 0.4, 0.75, hp * CFrame.new(0, 0.25, -1.5) * ALONG_Z, Color3.fromRGB(70, 70, 75), Enum.Material.Metal)
		part(head, Vector3.one * 0.35, hp * CFrame.new(0, 0.25, -1.75), Color3.fromRGB(255, 150, 40), Enum.Material.Neon, Enum.PartType.Ball)
	elseif kind == "Tesla" then
		pivotY = 4.6
		cylinder(model, 3.4, 1.3, base * CFrame.new(0, 2.3, 0) * VERTICAL, COPPER, Enum.Material.Metal)
		for i, y in { 1.4, 2.4, 3.4 } do
			cylinder(model, 0.22, 2.4 - i * 0.3, base * CFrame.new(0, y, 0) * VERTICAL, DARK, Enum.Material.Metal)
		end
		local hp = base * CFrame.new(0, pivotY, 0)
		part(head, Vector3.one * 1.7, hp, t.Color, Enum.Material.Neon, Enum.PartType.Ball)
		cylinder(head, 0.15, 2.6, hp * CFrame.new(0, -0.9, 0) * VERTICAL, DARK, Enum.Material.Metal)
	elseif kind == "Thumper" then
		-- A guide column with a heavy ring weight the client slams into the floor
		pivotY = 3.1
		cylinder(model, 4.4, 0.9, base * CFrame.new(0, 2.8, 0) * VERTICAL, GUNMETAL, Enum.Material.Metal)
		cylinder(model, 0.3, 1.5, base * CFrame.new(0, 5.1, 0) * VERTICAL, DARK, Enum.Material.Metal)
		local ring = cylinder(model, 0.06, fp - 0.7, base * CFrame.new(0, 0.63, 0) * VERTICAL, t.Color, Enum.Material.Neon)
		ring.CanCollide = false
		local plate = cylinder(model, 0.12, 2.6, base * CFrame.new(0, 0.66, 0) * VERTICAL, Color3.fromRGB(70, 70, 75), Enum.Material.DiamondPlate)
		plate.CanCollide = false
		local hp = base * CFrame.new(0, pivotY, 0)
		cylinder(head, 1.3, 2.5, hp * VERTICAL, COPPER:Lerp(DARK, 0.6), Enum.Material.Metal)
		cylinder(head, 0.22, 2.56, hp * CFrame.new(0, 0.3, 0) * VERTICAL, t.Color, Enum.Material.Neon)
		cylinder(head, 0.22, 2.56, hp * CFrame.new(0, -0.3, 0) * VERTICAL, Color3.fromRGB(20, 20, 20))
	elseif kind == "Orbital" then
		-- A dish on a mast. It only points; the shot comes from above.
		pivotY = 3.4
		cylinder(model, 2.8, 0.8, base * CFrame.new(0, 2, 0) * VERTICAL, GUNMETAL, Enum.Material.Metal)
		part(model, Vector3.new(2.2, 0.9, 2.2), base * CFrame.new(0, 1.05, 0), GUNMETAL, Enum.Material.Metal)
		local hp = base * CFrame.new(0, pivotY, 0)
		local tilt = hp * CFrame.new(0, 0.5, -0.2) * CFrame.Angles(math.rad(50), 0, 0)
		cylinder(head, 0.3, 4, tilt * ALONG_Z, WHITE, Enum.Material.Metal)
		cylinder(head, 0.1, 3.4, tilt * CFrame.new(0, 0, -0.18) * ALONG_Z, WHITE:Lerp(Color3.new(0, 0, 0), 0.35), Enum.Material.Metal)
		cylinder(head, 1.7, 0.16, tilt * CFrame.new(0, 0, -1) * ALONG_Z, GUNMETAL, Enum.Material.Metal)
		part(head, Vector3.one * 0.55, tilt * CFrame.new(0, 0, -1.9), t.Color, Enum.Material.Neon, Enum.PartType.Ball)
		part(head, Vector3.new(0.7, 0.9, 0.9), hp * CFrame.new(0, 0, 0.3), GUNMETAL, Enum.Material.Metal)
	elseif kind == "Decoy" then
		-- An empty rack shell with far too many lights on it, and a beacon on top
		pivotY = 3.6
		part(model, Vector3.new(2.6, 6.2, 2), base * CFrame.new(0, 3.7, 0), GUNMETAL, Enum.Material.Metal)
		part(model, Vector3.new(2.9, 0.25, 2.3), base * CFrame.new(0, 6.9, 0), DARK, Enum.Material.Metal)
		for i = 1, 5 do
			for _, z in { -1.03, 1.03 } do
				local strip = part(model, Vector3.new(2.2, 0.28, 0.08), base * CFrame.new(0, 1.3 + (i - 1) * 1.15, z), t.Color, Enum.Material.Neon)
				strip.CanCollide = false
			end
		end
		local hp = base * CFrame.new(0, pivotY, 0)
		cylinder(head, 0.5, 0.25, hp * CFrame.new(0, 3.65, 0) * VERTICAL, DARK, Enum.Material.Metal)
		part(head, Vector3.one * 0.8, hp * CFrame.new(0, 4.1, 0), t.Color, Enum.Material.Neon, Enum.PartType.Ball)
	else -- AntiTank
		pivotY = 1.7
		for _, x in { -2, 2 } do
			cylinder(model, 0.5, 1.9, base * CFrame.new(x, 1.15, 0.6), Color3.fromRGB(30, 30, 30))
		end
		part(model, Vector3.new(3.6, 0.5, 1.2), base * CFrame.new(0, 1.2, 0.6), OLIVE)
		local hp = base * CFrame.new(0, pivotY, 0)
		part(head, Vector3.new(3.4, 2, 0.25), hp * CFrame.new(0, 0.55, -0.7) * CFrame.Angles(math.rad(-14), 0, 0), OLIVE)
		part(head, Vector3.new(1.1, 1, 1.8), hp * CFrame.new(0, 0.45, 0.5), OLIVE:Lerp(Color3.new(0, 0, 0), 0.2))
		cylinder(head, 5.2, 0.45, hp * CFrame.new(0, 0.55, -3.2) * ALONG_Z, GUNMETAL, Enum.Material.Metal)
		part(head, Vector3.new(0.75, 0.55, 0.75), hp * CFrame.new(0, 0.55, -5.8), Color3.fromRGB(70, 70, 75), Enum.Material.Metal)
		part(head, Vector3.new(0.3, 0.3, 1.4), hp * CFrame.new(1.2, -0.2, 1.5) * CFrame.Angles(math.rad(-30), 0, 0), OLIVE)
		part(head, Vector3.new(0.3, 0.3, 1.4), hp * CFrame.new(-1.2, -0.2, 1.5) * CFrame.Angles(math.rad(-30), 0, 0), OLIVE)
	end

	-- Invisible pivot the client rotates the head around
	local pivot = part(head, Vector3.one * 0.2, base * CFrame.new(0, pivotY, 0), DARK)
	pivot.Name = "Pivot"
	pivot.Transparency = 1
	head.PrimaryPart = pivot
	local muzzleOffset = ownMuzzle or ({
		Sentry = Vector3.new(0, 0.3, -2.7),
		Flamer = Vector3.new(0, 0.25, -1.9),
		Tesla = Vector3.new(0, 0, 0),
		AntiTank = Vector3.new(0, 0.55, -6.2),
		Orbital = Vector3.new(0, 1.95, -1.4),
	})[kind] or Vector3.zero
	local muzzle = Instance.new("Attachment")
	muzzle.Name = "Muzzle"
	muzzle.Position = muzzleOffset
	muzzle.Parent = pivot
	for _, p in head:GetDescendants() do
		if p:IsA("BasePart") then
			p.CanCollide = false
		end
	end
	if t.Base and not unique then
		-- Later models: recoloured plating, a bigger head, and a ring of light under it
		if kind ~= "Decoy" then -- a decoy's body is in the way of the rings
			local halo = cylinder(head, 0.12, fp * 0.62, base * CFrame.new(0, pivotY - 0.35, 0) * VERTICAL, t.Color, Enum.Material.Neon)
			halo.Transparency = 0.25
			local crown = cylinder(head, 0.08, fp * 0.4, base * CFrame.new(0, pivotY + (if kind == "Tesla" then 1.3 else 1.6), 0) * VERTICAL, t.Color, Enum.Material.Neon)
			crown.Transparency = 0.25
		end
		local glow = Instance.new("PointLight")
		glow.Color = t.Color
		glow.Range = 12
		glow.Brightness = 1.2
		glow.Parent = pivot
		for _, p in head:GetDescendants() do
			if p:IsA("BasePart") then
				p.CanCollide = false
			end
		end
		head:ScaleTo(1.25)
	end
	head.Parent = model

	local modifier = Instance.new("PathfindingModifier")
	modifier.PassThrough = true
	modifier.Parent = model
	return model, light, pivotY, top
end

local function healthBar(adornee: BasePart, height: number): (Frame, TextLabel)
	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.fromOffset(70, 22)
	billboard.StudsOffset = Vector3.new(0, height, 0)
	billboard.MaxDistance = 90
	billboard.Adornee = adornee
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, 0, 0, 12)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeTransparency = 0.3
	label.Parent = billboard
	local back = Instance.new("Frame")
	back.Position = UDim2.fromOffset(0, 14)
	back.Size = UDim2.new(1, 0, 0, 5)
	back.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
	back.BorderSizePixel = 0
	back.Parent = billboard
	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = Color3.fromRGB(80, 230, 120)
	fill.BorderSizePixel = 0
	fill.Parent = back
	billboard.Parent = adornee
	return fill, label
end

local function powered(t: Turret): boolean
	return t.Record.Cable == 2
end

local function updateStatus(t: Turret)
	local on = powered(t)
	t.Bar.Size = UDim2.fromScale(math.clamp(t.Health / t.MaxHealth, 0, 1), 1)
	t.Bar.BackgroundColor3 = if t.Disabled then Color3.fromRGB(255, 70, 70) else Color3.fromRGB(80, 230, 120)
	t.Label.Text = if t.Disabled then "OFFLINE" elseif not on then "NO POWER" elseif t.Operator then `Lv {t.Record.Level} MANNED` else `Lv {t.Record.Level}`
	t.Label.TextColor3 = if t.Disabled then Color3.fromRGB(255, 90, 90) elseif not on then Color3.fromRGB(255, 170, 40) else Color3.new(1, 1, 1)
	t.Light.Color = if t.Disabled then Color3.fromRGB(255, 50, 50) elseif not on then Color3.fromRGB(45, 45, 50) else Color3.fromRGB(60, 255, 110)
	-- The client droops and stops animating a turret that is offline for either reason
	t.Model:SetAttribute("Disabled", t.Disabled or not on)
	t.Model:SetAttribute("Powered", on)
end

-- The floor cable from the junction box to the back of the breaker cabinet
local function renderCable(def: Defense, model: Model, record: Config.TurretRecord, footprint: number)
	local route = Config.TurretCableRoute(record.X, record.Z, footprint)
	local thickness = 0.2
	local function run(a: Vector3, b: Vector3): BasePart?
		local length = (b - a).Magnitude
		if length < 0.05 then
			return nil
		end
		local seg = part(model, Vector3.new(thickness, thickness, length + thickness), CFrame.lookAt((a + b) / 2, b), POWER_ORANGE)
		seg.Name = "Cable"
		seg.CanCollide = false
		seg.CanQuery = false
		return seg
	end
	local first: BasePart? = nil
	local points = {}
	for i, point in route do
		points[i] = (def.Origin * CFrame.new(point)).Position
	end
	for i = 2, #points do
		local seg = run(points[i - 1], points[i])
		first = first or seg
	end
	-- Riser into the breaker's outlets
	local b = Config.Build.Breaker
	local last = points[#points]
	local outlet = (def.Origin * CFrame.new(b.X, 2, b.Z - 1.3)).Position
	local top = Vector3.new(last.X, outlet.Y, last.Z)
	local riser = part(model, Vector3.new(thickness, (top - last).Magnitude + thickness, thickness), CFrame.new((top + last) / 2), POWER_ORANGE)
	riser.Name = "Cable"
	riser.CanCollide = false
	riser.CanQuery = false
	run(top, Vector3.new(top.X, top.Y, outlet.Z))

	local box = model:FindFirstChild("Port_Power")
	local plug = box and box:FindFirstChild("Plug")
	if first and plug and plug:IsA("Attachment") then
		local floorEnd = Instance.new("Attachment")
		floorEnd.Name = "FloorEnd"
		floorEnd.Parent = first
		floorEnd.WorldCFrame = CFrame.new(points[1]) * CFrame.Angles(0, 0, -math.pi / 2)
		PlotService.Beam(plug, floorEnd, POWER_ORANGE, thickness, 0.5, 0.6, first)
	end
end

local function spawnTurret(def: Defense, record: Config.TurretRecord): Turret?
	local tt = Config.GetTurret(record.Type)
	if not tt then
		return nil
	end
	local id = tostring(def.NextId)
	def.NextId += 1
	local base = def.Origin * CFrame.new(record.X, GROUND_Y, record.Z)
	local model, light, pivotY, top = buildModel(tt, record.Level, base)
	model:SetAttribute("Kind", "Turret")
	model:SetAttribute("Owner", def.Owner.UserId)
	model:SetAttribute("Slot", id)
	model:SetAttribute("TurretType", tt.Id)
	model:SetAttribute("TurretBase", Config.TurretBase(tt))
	local port = model:FindFirstChild("Port_Power") :: BasePart
	port:SetAttribute("Kind", "TurretPort")
	port:SetAttribute("Owner", def.Owner.UserId)
	port:SetAttribute("Slot", id)
	if record.Cable == 2 then
		renderCable(def, model, record, tt.Footprint)
	end
	model:SetAttribute("Level", record.Level)
	model:SetAttribute("X", record.X)
	model:SetAttribute("Z", record.Z)
	model:SetAttribute("Range", tt.Range * D.LevelRange[record.Level])
	local adornee = (model:FindFirstChild("Head") :: Model).PrimaryPart :: BasePart
	local bar, label = healthBar(adornee, top or (if Config.TurretBase(tt) == "Tesla" then 2 else 2.6))
	local maxHealth = tt.Health * D.LevelDamage[record.Level]
	local t: Turret = {
		Id = id,
		Type = tt,
		Record = record,
		Model = model,
		Position = (base * CFrame.new(0, pivotY, 0)).Position,
		Health = maxHealth,
		MaxHealth = maxHealth,
		Disabled = false,
		NextShot = 0,
		Bar = bar,
		Label = label,
		Light = light,
		Flaming = false,
		LastAim = nil,
		Operator = nil,
		AimPoint = nil,
		Trigger = false,
	}
	updateStatus(t)
	model.Parent = def.Folder
	CollectionService:AddTag(model, "Turret")
	def.Turrets[id] = t
	return t
end

-- ── Combat ───────────────────────────────────────────────────────────────

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function aim(t: Turret, at: Vector3)
	if not t.LastAim or (t.LastAim - at).Magnitude > 0.75 then
		t.LastAim = at
		t.Model:SetAttribute("AimAt", at)
	end
end

local function setFlaming(t: Turret, on: boolean)
	if t.Flaming ~= on then
		t.Flaming = on
		t.Model:SetAttribute("Firing", on)
	end
end

local function pickTarget(raid: GnomeService.Raid, t: Turret, range: number): GnomeService.Gnome?
	local best: GnomeService.Gnome? = nil
	local bestScore = math.huge
	local reachesAir = Config.TurretReachesAir(t.Type)
	for _, g in raid.Gnomes do
		if g.Alive and (reachesAir or not g.Fly) then
			local d = (flat(g.Root.Position) - flat(t.Position)).Magnitude
			if d <= range then
				local score = if t.Type.PrefersArmor then -g.Health + d * 0.01 else d
				if t.Type.AntiAir and g.Fly then
					score -= 1e15 -- flak goes for whatever is flying first
				end
				if score < bestScore then
					best, bestScore = g, score
				end
			end
		end
	end
	return best
end

local function fire(def: Defense, raid: GnomeService.Raid, t: Turret, now: number, shots: { any })
	local tt = t.Type
	local level = t.Record.Level
	local damage = tt.Damage * D.LevelDamage[level] * def.Buff.Damage
	local range = tt.Range * D.LevelRange[level] * def.Buff.Range
	local wave = raid.Wave
	local rate = math.max(def.PowerFactor, 0.05) * def.Buff.Rate * (if now < def.OverclockUntil then 2 else 1)
	if wave then
		range *= wave.TurretRange or 1
		rate *= wave.TurretRate or 1
	end
	local target: GnomeService.Gnome? = nil
	local at: Vector3
	if t.Operator then
		-- Hand-aimed: it points where the operator points and only fires on their trigger
		range *= D.ManRange
		rate *= D.ManRate
		damage *= D.ManDamage + ((t.Operator :: Player):GetAttribute("ManBonus") :: number? or 0)
		local point = t.AimPoint
		if not point then
			setFlaming(t, false)
			return
		end
		local away = flat(point - t.Position)
		if away.Magnitude > range then
			local edge = t.Position + away.Unit * range
			point = Vector3.new(edge.X, point.Y, edge.Z)
		end
		at = point
		aim(t, at)
		if not t.Trigger then
			setFlaming(t, false)
			return
		end
		-- whatever is standing nearest the crosshair takes a single-target shot
		local bestDist = math.huge
		for _, g in raid.Gnomes do
			if g.Alive then
				local d = (flat(g.Root.Position) - flat(at)).Magnitude
				local reach = if g.Fly then 4 + GnomeService.BodyRadius(g) elseif Config.GnomeBase(g.Kind) == "Tank" then 9 else 4 + 2 * g.Kind.Scale
				if d <= reach and d < bestDist then
					target, bestDist = g, d
				end
			end
		end
	else
		target = pickTarget(raid, t, range)
		if not target then
			setFlaming(t, false)
			return
		end
		at = target.Root.Position
		aim(t, at)
	end
	if tt.AntiAir and target and target.Fly then
		damage *= tt.AntiAir
	end
	if now < t.NextShot then
		return
	end
	t.NextShot = now + 1 / (tt.FireRate * rate)

	local kind = Config.TurretBase(tt)
	if tt.Slow then
		-- One pulse of cold: everything in the ring is slowed until the next one
		local floor = Vector3.new(t.Position.X, GROUND_Y, t.Position.Z)
		for _, g in raid.Gnomes do
			if g.Alive and (flat(g.Root.Position) - flat(t.Position)).Magnitude <= range then
				GnomeService.Chill(g, tt.Slow, 1.5 / (tt.FireRate * rate))
			end
		end
		GnomeService.DamageArea(raid, floor, range, damage)
		table.insert(shots, { t.Model, "Cryo", { floor, Vector3.new(range, 0, 0) } })
	elseif kind == "Thumper" then
		-- One slam: everything standing inside the ring takes it
		local floor = Vector3.new(t.Position.X, GROUND_Y, t.Position.Z)
		GnomeService.DamageArea(raid, floor, range, damage, true)
		table.insert(shots, { t.Model, "Thumper", { floor, Vector3.new(range, 0, 0) } })
	elseif kind == "Orbital" then
		local splash = tt.Splash or 8
		GnomeService.DamageArea(raid, at, splash, damage)
		table.insert(shots, { t.Model, "Orbital", { at, Vector3.new(splash, 0, 0) } })
	elseif kind == "Flamer" then
		setFlaming(t, true)
		local dir = flat(at - t.Position).Unit
		local cosCone = math.cos(math.rad(tt.Cone or 30))
		local burned = {}
		for _, g in raid.Gnomes do
			local offset = flat(g.Root.Position - t.Position)
			local d = offset.Magnitude
			if g.Alive and not g.Fly and d <= range and (d < 2 or offset.Unit:Dot(dir) >= cosCone) then
				table.insert(burned, g)
			end
		end
		for _, g in burned do
			GnomeService.Damage(raid, g, damage)
		end
	elseif kind == "Tesla" and not target then
		table.insert(shots, { t.Model, "Tesla", { t.Position, at } }) -- a bolt into the floor
	elseif kind == "Tesla" and target then
		local hit = { target }
		local points = { t.Position, at }
		local seen = { [target] = true }
		local last = target
		for _ = 1, tt.Chain or 0 do
			local nextG, nextD = nil, tt.ChainRange or 15
			for _, g in raid.Gnomes do
				if g.Alive and not seen[g] then
					local d = (g.Root.Position - last.Root.Position).Magnitude
					if d < nextD then
						nextG, nextD = g, d
					end
				end
			end
			if not nextG then
				break
			end
			seen[nextG] = true
			table.insert(hit, nextG)
			table.insert(points, nextG.Root.Position)
			last = nextG
		end
		for i, g in hit do
			GnomeService.Damage(raid, g, damage * 0.8 ^ (i - 1))
		end
		table.insert(shots, { t.Model, "Tesla", points })
	elseif tt.Splash then
		GnomeService.DamageArea(raid, at, tt.Splash, damage)
		table.insert(shots, { t.Model, kind, { at } })
	else
		if target then
			GnomeService.Damage(raid, target, damage)
		end
		table.insert(shots, { t.Model, kind, { at } })
	end
end

-- ── Hand control ─────────────────────────────────────────────────────────

local function release(def: Defense, player: Player)
	local t = def.Operators[player]
	def.Operators[player] = nil
	if player.Parent then
		player:SetAttribute("Operating", "")
	end
	if t and t.Operator == player then
		t.Operator = nil
		t.AimPoint = nil
		t.Trigger = false
		if def.Turrets[t.Id] == t then
			setFlaming(t, false)
			updateStatus(t)
		end
	end
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 then
		return nil
	end
	return character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- Lets go of the controls for anyone who walked off, died or lost their turret
local function checkOperators(def: Defense)
	for player, t in def.Operators do
		local root = rootOf(player)
		if
			not player.Parent
			or not root
			or def.Turrets[t.Id] ~= t
			or t.Disabled
			or not powered(t)
			or (flat(root.Position) - flat(t.Position)).Magnitude > D.ManLeash
		then
			release(def, player)
		end
	end
end

local function run(def: Defense)
	while def.Running do
		task.wait(0.1)
		local raid = def.Raid
		if not raid or not def.Running then
			continue
		end
		local now = os.clock()
		local shots = {}
		checkOperators(def)
		for _, t in def.Turrets do
			if t.Type.Damage <= 0 then
				continue -- decoys just stand there and take it
			end
			if t.Disabled or not powered(t) or (raid.Count <= 0 and not t.Operator) then
				setFlaming(t, false)
			else
				fire(def, raid, t, now, shots)
			end
		end
		if #shots > 0 then
			def.Fx("TurretShots", shots)
		end
	end
end

-- ── Public API ───────────────────────────────────────────────────────────

function TurretService.New(owner: Player, origin: CFrame, parent: Instance, records: { Config.TurretRecord }, fx: (string, ...any) -> ()): Defense
	local folder = Instance.new("Folder")
	folder.Name = "Turrets"
	folder.Parent = parent
	local def: Defense = {
		Owner = owner,
		Origin = origin,
		Folder = folder,
		Records = records,
		Turrets = {},
		NextId = 1,
		Raid = nil,
		Fx = fx,
		Running = true,
		PowerFactor = 1,
		Operators = {},
		Buff = { Damage = 1, Rate = 1, Range = 1, Armor = 1, Draw = 1 },
		OverclockUntil = 0,
	}
	for _, record in records do
		spawnTurret(def, record)
	end
	task.spawn(run, def)
	return def
end

function TurretService.SetRaid(def: Defense, raid: GnomeService.Raid)
	def.Raid = raid
end

function TurretService.Stop(def: Defense)
	def.Running = false
	def.Folder:Destroy()
end

-- Puts `player` at the controls of turret `id`. Returns (success, message).
function TurretService.Operate(def: Defense, player: Player, id: any): (boolean, string?)
	local t = if type(id) == "string" then def.Turrets[id] else nil
	local root = rootOf(player)
	if not t or not root then
		return false, "No turret there"
	elseif t.Type.Damage <= 0 then
		return false, "Nothing on this one to aim"
	elseif t.Disabled then
		return false, "It's offline until the raid is over"
	elseif not powered(t) then
		return false, "It has no power"
	elseif t.Operator and t.Operator ~= player then
		return false, `{t.Operator.DisplayName} is on that one`
	elseif (flat(root.Position) - flat(t.Position)).Magnitude > D.ManReach then
		return false, "Get closer"
	end
	release(def, player)
	def.Operators[player] = t
	t.Operator = player
	t.AimPoint = nil
	t.Trigger = false
	player:SetAttribute("Operating", t.Id)
	updateStatus(t)
	return true, `You have the {t.Type.Name}. Hold click to fire. E or walk away to let go.`
end

function TurretService.Release(def: Defense, player: Player)
	release(def, player)
end

-- Where the operator is pointing, and whether they are holding fire
function TurretService.Aim(def: Defense, player: Player, point: any, trigger: any)
	local t = def.Operators[player]
	if not t or typeof(point) ~= "Vector3" or point.X ~= point.X or point.Y ~= point.Y or point.Z ~= point.Z then
		return
	end
	t.AimPoint = point
	t.Trigger = trigger == true
end

function TurretService.Count(def: Defense): number
	return #def.Records
end

-- Returns an error message, or nil if (x, z) is free of other turrets.
function TurretService.CheckSpace(def: Defense, x: number, z: number, footprint: number): string?
	for _, t in def.Turrets do
		local half = (footprint + t.Type.Footprint) / 2
		if math.abs(t.Record.X - x) < half and math.abs(t.Record.Z - z) < half then
			return "Too close to another turret"
		end
	end
	return nil
end

function TurretService.Place(def: Defense, tt: Config.TurretType, x: number, z: number): Turret?
	local record: Config.TurretRecord = { Type = tt.Id, X = x, Z = z, Level = 1, Cable = 0 }
	table.insert(def.Records, record)
	return spawnTurret(def, record)
end

function TurretService.Find(def: Defense, id: string): Turret?
	return def.Turrets[id]
end

-- Watts the cabled turrets pull from the breaker
function TurretService.Draw(def: Defense): number
	local watts = 0
	for _, record in def.Records do
		local tt = Config.GetTurret(record.Type)
		if tt and record.Cable == 2 then
			watts += tt.Watts
		end
	end
	return watts * def.Buff.Draw
end

function TurretService.SetPowerFactor(def: Defense, factor: number)
	def.PowerFactor = math.clamp(factor, 0, 1)
end

-- The power cable has been plugged in: redraw the turret with its cable run
function TurretService.Connect(def: Defense, t: Turret): Turret?
	t.Record.Cable = 2
	def.Turrets[t.Id] = nil
	t.Model:Destroy()
	return spawnTurret(def, t.Record)
end

function TurretService.PlugOf(t: Turret): Attachment?
	local box = t.Model:FindFirstChild("Port_Power")
	local plug = box and box:FindFirstChild("Plug")
	return if plug and plug:IsA("Attachment") then plug else nil
end

function TurretService.Upgrade(def: Defense, t: Turret)
	t.Record.Level += 1
	def.Turrets[t.Id] = nil
	t.Model:Destroy()
	spawnTurret(def, t.Record)
end

-- Removes the turret and returns how much it was worth
function TurretService.Sell(def: Defense, t: Turret): number
	local value = t.Type.Cost
	for level = 2, t.Record.Level do
		value += Config.UpgradeCost(t.Type, level - 1) or 0
	end
	local index = table.find(def.Records, t.Record)
	if index then
		table.remove(def.Records, index)
	end
	def.Turrets[t.Id] = nil
	t.Model:Destroy()
	return math.floor(value * D.SellRefund)
end

function TurretService.Damage(def: Defense, t: Turret, amount: number)
	if t.Disabled or def.Turrets[t.Id] ~= t then
		return
	end
	t.Health -= amount * def.Buff.Armor
	if t.Health <= 0 then
		t.Health = 0
		t.Disabled = true
		setFlaming(t, false)
		def.Fx("Boom", t.Position, 5)
	end
	updateStatus(t)
end

-- Hands some health back; an offline turret comes back once it has enough
function TurretService.Repair(def: Defense, t: Turret, amount: number)
	if def.Turrets[t.Id] ~= t then
		return
	end
	t.Health = math.min(t.Health + amount, t.MaxHealth)
	if t.Disabled and t.Health >= t.MaxHealth * Config.RobotRules.ReviveAt then
		t.Disabled = false
	end
	updateStatus(t)
end

function TurretService.RepairAll(def: Defense)
	for _, t in def.Turrets do
		t.Health = t.MaxHealth
		t.Disabled = false
		updateStatus(t)
	end
end

return TurretService
