--!strict
-- Builds each player's endless warehouse and renders everything in it: the
-- delivery pallet and its crates, racks with their bays, parts, ports and cables.
-- The tile grid lines are generated client-side around the camera
-- (see client/Environment), so only gameplay pieces live here.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

pcall(function()
	game:GetService("PhysicsService"):RegisterCollisionGroup("Floor")
end)

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Format)

export type Plot = {
	Index: number,
	Owner: Player,
	Origin: CFrame,
	Model: Model,
	Pads: { [string]: BasePart },
	Racks: { [string]: Model },
	Stock: Folder,
	CorePlug: Attachment,
	BreakerPlug: Attachment,
	Core: BasePart,
	CoreStack: Folder, -- extra units stacked on the core as it's upgraded
	CoreSign: BillboardGui,
	CoreLabel: TextLabel,
	BreakerSide: Attachment, -- where hamster wheel cables come in
	BreakerLabel: TextLabel,
	WheelPads: { [string]: BasePart },
	Wheels: { [string]: Model },
	Matrix: BasePart, -- the obelisk you feed money into
	MatrixLabel: TextLabel,
	MatrixBands: Folder,
}

local PlotService = {}

local W = Config.Warehouse
local TILE = 2048 -- max part size; floor/ceiling are 3x3 tiles of this

local COLORS = {
	Floor = Color3.fromRGB(255, 255, 255),
	Ceiling = Color3.fromRGB(255, 255, 255),
	PadLine = Color3.fromRGB(240, 200, 40),
	PadFill = Color3.fromRGB(240, 200, 40),
	RackBody = Color3.fromRGB(24, 25, 29),
	RackFrame = Color3.fromRGB(58, 60, 68),
	Blade = Color3.fromRGB(38, 40, 46),
	Online = Color3.fromRGB(60, 255, 110),
	Offline = Color3.fromRGB(255, 60, 60),
	Cable = Color3.fromRGB(40, 110, 230),
	Power = Color3.fromRGB(255, 140, 40),
	Amber = Color3.fromRGB(255, 170, 40),
	Off = Color3.fromRGB(45, 45, 50),
	Opening = Color3.fromRGB(10, 10, 12),
	EmptyBay = Color3.fromRGB(44, 47, 56),
	Cardboard = Color3.fromRGB(196, 160, 110),
	Wood = Color3.fromRGB(150, 110, 70),
}

-- One colour per switch port, so you can trace a patch cable by eye
local PATCH_COLORS = {
	Color3.fromRGB(250, 210, 60),
	Color3.fromRGB(90, 230, 120),
	Color3.fromRGB(255, 110, 180),
	Color3.fromRGB(235, 235, 240),
}

local MATRIX_GREEN = Color3.fromRGB(60, 255, 120)

local plotsFolder = Instance.new("Folder")
plotsFolder.Name = "Plots"
plotsFolder.Parent = Workspace

local usedIndices: { [number]: boolean } = {}

local function makePart(name: string, size: Vector3, cframe: CFrame, color: Color3, material: Enum.Material?, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material or Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function decor(part: BasePart): BasePart
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	return part
end

-- Clickable but walk-through
local function target(part: BasePart, kind: string, owner: Player, slot: string): BasePart
	part.CanCollide = false
	part.CanTouch = false
	part:SetAttribute("Kind", kind)
	part:SetAttribute("Owner", owner.UserId)
	part:SetAttribute("Slot", slot)
	return part
end

local function sign(adornee: BasePart, text: string, color: Color3, offsetY: number): (BillboardGui, TextLabel)
	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.fromOffset(150, 26)
	billboard.StudsOffset = Vector3.new(0, offsetY, 0)
	billboard.MaxDistance = 90
	billboard.Adornee = adornee
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextStrokeTransparency = 0.3
	label.TextColor3 = color
	label.Text = text
	label.Parent = billboard
	billboard.Parent = adornee
	return billboard, label
end

-- A socket's attachment: its X axis points straight out of `face`, which is
-- what Beam curves bend along.
local function plug(part: BasePart, offset: CFrame): Attachment
	local a = Instance.new("Attachment")
	a.Name = "Plug"
	a.CFrame = offset
	a.Parent = part
	return a
end
local OUT_FRONT = CFrame.Angles(0, -math.pi / 2, 0) -- X axis -> +Z
local OUT_BACK = CFrame.Angles(0, math.pi / 2, 0) -- X axis -> -Z

local function buildWarehouse(plot: Plot)
	local o = plot.Origin
	local model = plot.Model
	local h = W.CeilingHeight

	-- Floor and ceiling: 3x3 tiles so they run past the fog in every direction
	for tx = -1, 1 do
		for tz = -1, 1 do
			local offset = CFrame.new(tx * TILE, 0, tz * TILE)
			local floor = makePart("Floor", Vector3.new(TILE, 1, TILE), o * offset * CFrame.new(0, 0.5, 0), COLORS.Floor, Enum.Material.SmoothPlastic, model)
			floor.CollisionGroup = "Floor" -- the one thing the biggest gnomes still collide with
			local ceiling = makePart("Ceiling", Vector3.new(TILE, 2, TILE), o * offset * CFrame.new(0, 1 + h + 1, 0), COLORS.Ceiling, Enum.Material.SmoothPlastic, model)
			ceiling.CastShadow = false
		end
	end

	-- Boundary far out in the fog. Nobody leaves.
	local span = W.Bounds * 2
	for _, b in
		{
			{ Vector3.new(span, h, 4), CFrame.new(0, 1 + h / 2, -W.Bounds) },
			{ Vector3.new(span, h, 4), CFrame.new(0, 1 + h / 2, W.Bounds) },
			{ Vector3.new(4, h, span), CFrame.new(-W.Bounds, 1 + h / 2, 0) },
			{ Vector3.new(4, h, span), CFrame.new(W.Bounds, 1 + h / 2, 0) },
		}
	do
		-- Solid white and deep in the fog: renders as pure fog colour and hides the sky
		local wall = makePart("Boundary", b[1], o * b[2], COLORS.Floor, nil, model)
		wall.CanQuery = false
		wall.CastShadow = false
	end

	-- Floor-standing network core between spawn and the rack grid
	local core = makePart("NetworkCore", Vector3.new(6, 9, 4), o * CFrame.new(0, 1 + 4.5, -6), COLORS.RackBody, Enum.Material.Metal, model)
	for i = 0, 5 do
		local port = makePart("Port", Vector3.new(4.6, 0.25, 0.1), core.CFrame * CFrame.new(0, 3 - i * 0.9, 2.05), COLORS.Online, Enum.Material.Neon, model)
		decor(port)
		CollectionService:AddTag(port, "BlinkLed")
	end
	target(core, "Source", plot.Owner, "Core")
	core.CanCollide = true
	decor(makePart("Jacks", Vector3.new(2.4, 0.6, 0.1), core.CFrame * CFrame.new(-0.6, -3.3, -2.05), COLORS.Cable, Enum.Material.Neon, model))
	plot.CorePlug = plug(core, CFrame.new(-0.6, -3.3, -2.05) * OUT_BACK)
	plot.Core = core
	plot.CoreSign, plot.CoreLabel = sign(core, "NETWORK CORE", COLORS.Cable, 5.4)
	plot.CoreSign.Size = UDim2.fromOffset(230, 44)
	plot.CoreStack = Instance.new("Folder")
	plot.CoreStack.Name = "CoreStack"
	plot.CoreStack.Parent = model

	-- Floor-standing breaker cabinet: every rack's power cable starts here
	local b = Config.Build.Breaker
	local breaker = makePart("Breaker", Vector3.new(4, 7, 2.5), o * CFrame.new(b.X, 1 + 3.5, b.Z), Color3.fromRGB(70, 72, 80), Enum.Material.Metal, model)
	target(breaker, "Source", plot.Owner, "Breaker")
	breaker.CanCollide = true
	for i = 0, 4 do
		decor(makePart("Stripe", Vector3.new(0.5, 0.5, 0.06), breaker.CFrame * CFrame.new(-1.4 + i * 0.7, 2.6, 1.28), if i % 2 == 0 then COLORS.PadLine else COLORS.RackBody, nil, model))
	end
	decor(makePart("Lever", Vector3.new(0.4, 1.2, 0.3), breaker.CFrame * CFrame.new(1.1, 0.6, 1.35), Color3.fromRGB(220, 50, 50), nil, model))
	decor(makePart("Meter", Vector3.new(1.6, 1, 0.08), breaker.CFrame * CFrame.new(-0.7, 0.8, 1.28), COLORS.Online, Enum.Material.Neon, model))
	decor(makePart("Outlets", Vector3.new(2.4, 0.6, 0.1), breaker.CFrame * CFrame.new(0, -2.5, -1.3), COLORS.Power, Enum.Material.Neon, model))
	plot.BreakerPlug = plug(breaker, CFrame.new(0, -2.5, -1.3) * OUT_BACK)
	decor(makePart("Inlets", Vector3.new(0.1, 0.6, 1.6), breaker.CFrame * CFrame.new(2.02, -2.5, 0), COLORS.Power, Enum.Material.Neon, model))
	plot.BreakerSide = plug(breaker, CFrame.new(2.05, -2.5, 0))
	local breakerSign, breakerLabel = sign(breaker, "POWER", COLORS.Power, 4.6)
	breakerSign.Size = UDim2.fromOffset(230, 44)
	plot.BreakerLabel = breakerLabel

	-- The Matrix: a black obelisk that owns the place. You feed it money.
	local m = Config.MatrixSpot
	local obelisk = makePart("Matrix", Vector3.new(3, 13, 3), o * CFrame.new(m.X, 1 + 6.5, m.Z), Color3.fromRGB(8, 10, 9), Enum.Material.SmoothPlastic, model)
	target(obelisk, "Matrix", plot.Owner, "Matrix")
	obelisk.CanCollide = true
	decor(makePart("Plinth", Vector3.new(4.4, 0.4, 4.4), o * CFrame.new(m.X, 1.2, m.Z), COLORS.RackBody, Enum.Material.Metal, model))
	for i = 0, 5 do
		-- Falling-code strips down the front and back faces
		for _, side in { 1, -1 } do
			local strip = decor(makePart("Code", Vector3.new(0.12, 1.5 + (i * 7 % 5) * 0.6, 0.06), obelisk.CFrame * CFrame.new(-1.1 + i * 0.44, 4 - (i * 5 % 7), side * 1.52), MATRIX_GREEN, Enum.Material.Neon, model))
			CollectionService:AddTag(strip, "BlinkLed")
		end
	end
	decor(makePart("Slot", Vector3.new(1.6, 0.25, 0.1), obelisk.CFrame * CFrame.new(0, -3.6, 1.52), MATRIX_GREEN, Enum.Material.Neon, model))
	local matrixSign, matrixLabel = sign(obelisk, "THE MATRIX", MATRIX_GREEN, 7.8)
	matrixSign.Size = UDim2.fromOffset(260, 46)
	plot.Matrix = obelisk
	plot.MatrixLabel = matrixLabel
	plot.MatrixBands = Instance.new("Folder")
	plot.MatrixBands.Name = "MatrixBands"
	plot.MatrixBands.Parent = model

	-- Delivery pallet: everything you order lands here
	local d = Config.Build.Depot
	local pallet = makePart("Pallet", Vector3.new(9, 0.4, 7), o * CFrame.new(d.X, 1.2, d.Z), COLORS.Wood, Enum.Material.Wood, model)
	target(pallet, "Depot", plot.Owner, "")
	pallet.CanCollide = true
	for i = -1, 1 do
		decor(makePart("Skid", Vector3.new(9, 0.25, 0.8), pallet.CFrame * CFrame.new(0, -0.3, i * 2.8), COLORS.Wood, Enum.Material.Wood, model))
	end
	local pole = decor(makePart("SignPole", Vector3.new(0.3, 7, 0.3), o * CFrame.new(d.X - 5.2, 4.5, d.Z - 3.6), COLORS.RackFrame, Enum.Material.Metal, model))
	sign(pole, "DELIVERIES", COLORS.PadLine, 3.9)
	plot.Stock = Instance.new("Folder")
	plot.Stock.Name = "Stock"
	plot.Stock.Parent = model

	-- Trash can: drop a part you don't want in here for half its price back
	local t = Config.Trash.Spot
	local binColor = Color3.fromRGB(70, 95, 80)
	local bin = makePart("TrashCan", Vector3.new(2.6, 3.4, 2.6), o * CFrame.new(t.X, 1 + 1.7, t.Z), binColor, Enum.Material.Metal, model)
	target(bin, "Trash", plot.Owner, "")
	bin.CanCollide = true
	decor(makePart("TrashRim", Vector3.new(2.9, 0.25, 2.9), bin.CFrame * CFrame.new(0, 1.75, 0), COLORS.RackFrame, Enum.Material.Metal, model))
	decor(makePart("TrashMouth", Vector3.new(2.3, 0.05, 2.3), bin.CFrame * CFrame.new(0, 1.88, 0), Color3.fromRGB(15, 15, 18), nil, model))
	for i = -1, 1 do
		decor(makePart("TrashRib", Vector3.new(0.15, 2.8, 2.65), bin.CFrame * CFrame.new(i * 0.8, 0, 0), binColor:Lerp(Color3.new(0, 0, 0), 0.25), Enum.Material.Metal, model))
	end
	sign(bin, "TRASH", Color3.fromRGB(150, 220, 160), 3)

	-- The desk: an old beige computer where parts, upgrades and turrets are ordered
	local k = Config.Build.Desk
	local wood = Color3.fromRGB(120, 85, 55)
	local beige = Color3.fromRGB(214, 206, 184)
	local desk = o * CFrame.new(k.X, 1, k.Z)
	local top = makePart("DeskTop", Vector3.new(7, 0.3, 3.2), desk * CFrame.new(0, 3.15, 0), wood, Enum.Material.Wood, model)
	for _, leg in { Vector3.new(-3.2, 1.5, -1.3), Vector3.new(3.2, 1.5, -1.3), Vector3.new(-3.2, 1.5, 1.3), Vector3.new(3.2, 1.5, 1.3) } do
		makePart("DeskLeg", Vector3.new(0.3, 3, 0.3), desk * CFrame.new(leg), COLORS.RackFrame, Enum.Material.Metal, model)
	end
	decor(makePart("DeskDrawers", Vector3.new(1.8, 2.2, 2.8), desk * CFrame.new(2.3, 1.9, 0), wood, Enum.Material.Wood, model))
	-- Tower, fat CRT, keyboard and mouse
	decor(makePart("Tower", Vector3.new(0.9, 2, 2), top.CFrame * CFrame.new(-2.6, 1.15, -0.2), beige, nil, model))
	decor(makePart("TowerLed", Vector3.new(0.12, 0.12, 0.05), top.CFrame * CFrame.new(-2.6, 1.7, 0.82), COLORS.Online, Enum.Material.Neon, model))
	decor(makePart("MonitorStand", Vector3.new(1.2, 0.3, 1.2), top.CFrame * CFrame.new(0, 0.3, -0.3), beige, nil, model))
	local monitor = makePart("Computer", Vector3.new(2.8, 2.3, 2.2), top.CFrame * CFrame.new(0, 1.6, -0.3), beige, nil, model)
	target(monitor, "Computer", plot.Owner, "")
	monitor.CanCollide = true
	local screen = decor(makePart("Screen", Vector3.new(2.3, 1.8, 0.06), monitor.CFrame * CFrame.new(0, 0.05, 1.11), Color3.fromRGB(0, 128, 128), Enum.Material.Neon, model))
	local face = Instance.new("SurfaceGui")
	face.Face = Enum.NormalId.Back -- the +Z side, toward the chair
	face.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	face.PixelsPerStud = 60
	face.LightInfluence = 0
	face.Parent = screen
	local bar = Instance.new("Frame")
	bar.AnchorPoint = Vector2.new(0, 1)
	bar.Position = UDim2.fromScale(0, 1)
	bar.Size = UDim2.new(1, 0, 0, 12)
	bar.BackgroundColor3 = Color3.fromRGB(192, 192, 192)
	bar.BorderSizePixel = 0
	bar.Parent = face
	for i, color in { Color3.fromRGB(255, 220, 90), Color3.fromRGB(120, 230, 140), Color3.fromRGB(255, 120, 120) } do
		local icon = Instance.new("Frame")
		icon.Position = UDim2.fromOffset(10, 8 + (i - 1) * 26)
		icon.Size = UDim2.fromOffset(18, 18)
		icon.BackgroundColor3 = color
		icon.BorderSizePixel = 0
		icon.Parent = face
	end
	decor(makePart("Keyboard", Vector3.new(2.2, 0.15, 0.8), top.CFrame * CFrame.new(0, 0.23, 1.05), beige, nil, model))
	decor(makePart("Mouse", Vector3.new(0.35, 0.15, 0.5), top.CFrame * CFrame.new(1.7, 0.23, 1.05), beige, nil, model))
	-- Office chair, pushed back so you can walk up
	local chair = desk * CFrame.new(-0.4, 0, 3.6) * CFrame.Angles(0, math.rad(20), 0)
	decor(makePart("ChairSeat", Vector3.new(1.8, 0.3, 1.8), chair * CFrame.new(0, 1.9, 0), COLORS.RackBody, Enum.Material.Fabric, model))
	decor(makePart("ChairBack", Vector3.new(1.8, 2, 0.3), chair * CFrame.new(0, 3, 0.85), COLORS.RackBody, Enum.Material.Fabric, model))
	decor(makePart("ChairPost", Vector3.new(0.3, 1.7, 0.3), chair * CFrame.new(0, 0.9, 0), COLORS.RackFrame, Enum.Material.Metal, model))
	decor(makePart("ChairBase", Vector3.new(1.6, 0.15, 1.6), chair * CFrame.new(0, 0.1, 0), COLORS.RackFrame, Enum.Material.Metal, model))
	sign(monitor, "COMPUTER", Color3.fromRGB(0, 200, 200), 2.2)
end

-- One glowing band around the obelisk per level reached; the sign shows what
-- the next level costs and how much has been paid in.
function PlotService.RenderMatrix(plot: Plot, level: number, paid: number)
	if plot.MatrixBands:GetAttribute("Level") ~= level then
		plot.MatrixBands:SetAttribute("Level", level)
		plot.MatrixBands:ClearAllChildren()
		for i = 1, level do
			local band = decor(makePart("Band", Vector3.new(3.3, 0.22, 3.3), plot.Matrix.CFrame * CFrame.new(0, -5.6 + i * 1.15, 0), MATRIX_GREEN, Enum.Material.Neon, plot.MatrixBands))
			CollectionService:AddTag(band, "BlinkLed")
		end
	end
	local nextLevel = Config.MatrixLevels[level + 1]
	plot.MatrixLabel.Text = if nextLevel
		then `THE MATRIX  LV {level}\n{Format.Money(paid)} / {Format.Money(nextLevel.Cost)}`
		else `THE MATRIX  LV {level}\nIT IS PLEASED`
end

-- The network core grows a unit taller with every upgrade, and its sign shows
-- how much of its bandwidth is in use.
function PlotService.RenderCore(plot: Plot, tier: number, load: number, capacity: number)
	local core = plot.Core
	if plot.CoreStack:GetAttribute("Tier") ~= tier then
		plot.CoreStack:SetAttribute("Tier", tier)
		plot.CoreStack:ClearAllChildren()
		local stage = (tier + 1) // 2 -- one look per pair of tiers (there used to be half as many)
		local units = math.min(stage - 1, 5) -- the ceiling is only so high
		for i = 1, units do
			local unit = makePart("CoreUnit", Vector3.new(5.4, 2.8, 3.6), core.CFrame * CFrame.new(0, 4.5 + 0.1 + (i - 1) * 3 + 1.4, 0), COLORS.RackBody, Enum.Material.Metal, plot.CoreStack)
			decor(makePart("Collar", Vector3.new(5.8, 0.2, 4), unit.CFrame * CFrame.new(0, -1.5, 0), COLORS.RackFrame, Enum.Material.Metal, plot.CoreStack))
			for row = 0, 1 do
				local led = decor(makePart("Port", Vector3.new(4.2, 0.22, 0.1), unit.CFrame * CFrame.new(0, 0.5 - row * 0.9, 1.85), PATCH_COLORS[(i + row) % #PATCH_COLORS + 1], Enum.Material.Neon, plot.CoreStack))
				CollectionService:AddTag(led, "BlinkLed")
			end
		end
		if stage > 6 then
			-- Past what fits in the room, the stack starts to glow instead
			local glow = decor(makePart("Aura", Vector3.new(6.4, 15.6, 4.6), core.CFrame * CFrame.new(0, 4.5 + 7.6, 0), PATCH_COLORS[stage % #PATCH_COLORS + 1], Enum.Material.ForceField, plot.CoreStack))
			glow.Transparency = math.max(0.75 - (stage - 6) * 0.12, 0.1)
		end
		plot.CoreSign.StudsOffset = Vector3.new(0, 5.6 + units * 3, 0)
	end
	local info = Config.CoreTiers[tier] or Config.CoreTiers[1]
	local over = load > capacity
	plot.CoreLabel.Text = `{string.upper(info.Name)}\n{Format.Number(load)}/{Format.Number(capacity)} Gb{if over then "  OVERLOADED" else ""}`
	plot.CoreLabel.TextColor3 = if over then COLORS.Offline else COLORS.Cable
end

local function makePad(plot: Plot, slot: string)
	local x, z = Config.SlotPosition(tonumber(slot) :: number)
	local cf = plot.Origin * CFrame.new(x, 1.02, z)

	-- Clickable footprint, almost invisible
	local pad = makePart("Pad" .. slot, Vector3.new(5, 0.05, 4), cf, COLORS.PadFill, Enum.Material.SmoothPlastic, plot.Model)
	pad.Transparency = 0.92
	pad.CanCollide = false
	pad.CastShadow = false
	pad:SetAttribute("Kind", "Pad")
	pad:SetAttribute("Owner", plot.Owner.UserId)
	pad:SetAttribute("Slot", slot)

	-- Painted outline
	for _, line in
		{
			{ Vector3.new(5, 0.06, 0.25), CFrame.new(0, 0, -2) },
			{ Vector3.new(5, 0.06, 0.25), CFrame.new(0, 0, 2) },
			{ Vector3.new(0.25, 0.06, 4), CFrame.new(-2.5, 0, 0) },
			{ Vector3.new(0.25, 0.06, 4), CFrame.new(2.5, 0, 0) },
		}
	do
		local stripe = makePart("Outline", line[1], cf * line[2], COLORS.PadLine, Enum.Material.SmoothPlastic, pad)
		decor(stripe)
	end
	plot.Pads[slot] = pad
end

local function hidePad(pad: BasePart)
	pad.Transparency = 1
	pad.CanQuery = false
	for _, child in pad:GetChildren() do
		if child:IsA("BasePart") then
			child.Transparency = 1
		end
	end
end

-- Show pads for every occupied row plus one fresh row past the furthest rack.
function PlotService.RefreshPads(plot: Plot, racks: { [string]: any })
	local furthest = 0
	for slot in racks do
		furthest = math.max(furthest, tonumber(slot) or 0)
	end
	local rows = math.ceil(furthest / W.Columns) + 1
	local count = math.min(rows * W.Columns, Config.MaxRacks)
	for i = 1, count do
		local slot = tostring(i)
		if not plot.Pads[slot] then
			makePad(plot, slot)
		end
		if racks[slot] then
			hidePad(plot.Pads[slot])
		end
	end
end

-- A free-standing elevator booth out in the void: the way to the other floors.
-- Its open side faces the racks.
local function elevatorFrame(plot: Plot): CFrame
	local k = Config.Elevator.Spot
	return plot.Origin * CFrame.new(k.X, 0, k.Z) * CFrame.Angles(0, -math.pi / 2, 0)
end

local function buildElevator(plot: Plot)
	local model = Instance.new("Model")
	model.Name = "Elevator"
	local e = elevatorFrame(plot)
	local steel = Color3.fromRGB(150, 156, 166)
	local dark = Color3.fromRGB(46, 50, 60)
	local brass = Color3.fromRGB(214, 176, 92)
	local floor = makePart("Floor", Vector3.new(9, 0.4, 8), e * CFrame.new(0, 0.2, 0), dark, Enum.Material.DiamondPlate, model)
	model.PrimaryPart = floor
	-- The side walls run the full depth; the back wall and the header sit
	-- between them and the roof sits on top, so no two faces share a plane.
	makePart("Back", Vector3.new(8, 11, 0.5), e * CFrame.new(0, 5.9, 3.75), steel, Enum.Material.Metal, model)
	for _, x in { -4.25, 4.25 } do
		makePart("Side", Vector3.new(0.5, 11, 8), e * CFrame.new(x, 5.9, 0), steel, Enum.Material.Metal, model)
		-- the doors stand open, one to each side, tucked behind the door frame
		local side = math.sign(x)
		decor(makePart("Door", Vector3.new(1.6, 9.6, 0.3), e * CFrame.new(side * 3.2, 5.2, -3.7), brass, Enum.Material.Metal, model))
	end
	makePart("Roof", Vector3.new(9, 0.5, 8), e * CFrame.new(0, 11.65, 0), steel, Enum.Material.Metal, model)
	decor(makePart("Header", Vector3.new(8, 1.4, 0.5), e * CFrame.new(0, 10.7, -3.75), dark, Enum.Material.Metal, model))
	decor(makePart("Rail", Vector3.new(8, 0.25, 0.25), e * CFrame.new(0, 3.6, 3.35), brass, Enum.Material.Metal, model))
	decor(makePart("Carpet", Vector3.new(7.6, 0.06, 7), e * CFrame.new(0, 0.43, 0), Color3.fromRGB(120, 30, 40), Enum.Material.Fabric, model))
	local lamp = decor(makePart("Lamp", Vector3.new(5, 0.2, 4), e * CFrame.new(0, 11.3, 0), Color3.fromRGB(255, 236, 190), Enum.Material.Neon, model))
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 226, 170)
	light.Range = 18
	light.Brightness = 1.2
	light.Parent = lamp
	-- Floor indicator over the door, and the call panel inside
	local display = decor(makePart("Display", Vector3.new(2.6, 0.9, 0.1), e * CFrame.new(0, 10.7, -4.06), Color3.fromRGB(20, 20, 24), nil, model))
	local face = Instance.new("SurfaceGui")
	face.Face = Enum.NormalId.Front
	face.CanvasSize = Vector2.new(260, 90)
	face.Parent = display
	local digits = Instance.new("TextLabel")
	digits.Size = UDim2.fromScale(1, 1)
	digits.BackgroundTransparency = 1
	digits.Font = Enum.Font.Code
	digits.TextScaled = true
	digits.TextColor3 = Color3.fromRGB(255, 170, 60)
	digits.Text = `LAYER {plot.Index}`
	digits.Parent = face
	local panel = makePart("Panel", Vector3.new(0.2, 2.2, 1.4), e * CFrame.new(3.9, 4.4, -1.5), dark, Enum.Material.Metal, model)
	panel.CanCollide = false
	decor(makePart("Button", Vector3.new(0.1, 0.4, 0.4), e * CFrame.new(3.76, 4.8, -1.5), brass, Enum.Material.Neon, model))
	local _, label = sign(lamp, `ELEVATOR  -  LAYER {plot.Index}`, Color3.fromRGB(255, 200, 110), 2.4)
	label.TextSize = 15
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "Elevator"
	prompt.ObjectText = "Elevator"
	prompt.ActionText = "Choose a floor"
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = Config.Elevator.Reach
	prompt.RequiresLineOfSight = false
	prompt.Parent = panel
	model:SetAttribute("Floor", plot.Index)
	model:SetAttribute("Owner", plot.Owner.UserId)
	model:AddTag("Elevator")
	model.Parent = plot.Model
end

-- Where a rider stands when the doors open, looking out at the racks
function PlotService.ElevatorCFrame(plot: Plot): CFrame
	return elevatorFrame(plot) * CFrame.new(0, 3.6, 0.5)
end

function PlotService.Create(owner: Player): Plot
	local index = 1
	while usedIndices[index] do
		index += 1
	end
	usedIndices[index] = true

	local model = Instance.new("Model")
	model.Name = "Plot_" .. owner.Name

	local plot: Plot = {
		Index = index,
		Owner = owner,
		Origin = CFrame.new((index - 1) * W.PlotSpacing, 0, 0),
		Model = model,
		Pads = {},
		Racks = {},
		Stock = nil :: any,
		CorePlug = nil :: any,
		BreakerPlug = nil :: any,
		Core = nil :: any,
		CoreStack = nil :: any,
		CoreSign = nil :: any,
		CoreLabel = nil :: any,
		BreakerSide = nil :: any,
		BreakerLabel = nil :: any,
		WheelPads = {},
		Wheels = {},
		Matrix = nil :: any,
		MatrixLabel = nil :: any,
		MatrixBands = nil :: any,
	}
	buildWarehouse(plot)
	buildElevator(plot)
	model.Parent = plotsFolder
	return plot
end

function PlotService.Destroy(plot: Plot)
	plot.Model:Destroy()
	usedIndices[plot.Index] = nil
end

function PlotService.SpawnCFrame(plot: Plot): CFrame
	-- Just behind the network core, facing down the rack rows (-Z)
	return plot.Origin * CFrame.new(0, 4, 14)
end


-- ── Crates ───────────────────────────────────────────────────────────────

-- A boxed part, as it sits on the pallet or rides on your back.
-- A hamster, nose toward +X, standing on `cf`. Higher tiers look the part.
local PINK = Color3.fromRGB(255, 170, 180)
local function makeHamster(hamster: Config.Hamster, cf: CFrame, parent: Instance): Model
	local model = Instance.new("Model")
	model.Name = "Hamster"
	local material = if hamster.Tier >= 5 then Enum.Material.Neon elseif hamster.Tier == 4 then Enum.Material.Metal else Enum.Material.SmoothPlastic
	local function ball(name: string, size: number, at: Vector3, color: Color3, mat: Enum.Material?): Part
		local part = makePart(name, Vector3.one * size, cf * CFrame.new(at), color, mat or material, model)
		part.Shape = Enum.PartType.Ball
		decor(part)
		return part
	end
	local body = ball("Body", 1.15, Vector3.new(0, 0.58, 0), hamster.Color)
	model.PrimaryPart = body
	ball("Head", 0.8, Vector3.new(0.55, 0.86, 0), hamster.Color)
	ball("Tail", 0.22, Vector3.new(-0.6, 0.5, 0), hamster.Color)
	ball("Nose", 0.15, Vector3.new(0.95, 0.84, 0), PINK, Enum.Material.SmoothPlastic)
	local eye = if hamster.Tier >= 4 then Color3.fromRGB(80, 255, 255) else Color3.fromRGB(15, 15, 18)
	for _, side in { -1, 1 } do
		ball("Ear", 0.3, Vector3.new(0.5, 1.27, side * 0.27), PINK, Enum.Material.SmoothPlastic)
		ball("Eye", 0.13, Vector3.new(0.84, 0.99, side * 0.21), eye, if hamster.Tier >= 4 then Enum.Material.Neon else Enum.Material.SmoothPlastic)
		ball("Foot", 0.26, Vector3.new(0.2, 0.13, side * 0.3), PINK, Enum.Material.SmoothPlastic)
	end
	if hamster.Tier == 3 then
		decor(makePart("Headband", Vector3.new(0.5, 0.14, 0.84), cf * CFrame.new(0.5, 1.12, 0), Color3.fromRGB(230, 40, 40), nil, model))
	elseif hamster.Tier == 4 then
		decor(makePart("Antenna", Vector3.new(0.06, 0.6, 0.06), cf * CFrame.new(0.3, 1.5, 0), Color3.fromRGB(60, 62, 70), Enum.Material.Metal, model))
		ball("Beacon", 0.16, Vector3.new(0.3, 1.82, 0), Color3.fromRGB(255, 60, 60), Enum.Material.Neon)
	elseif hamster.Tier >= 5 then
		local light = Instance.new("PointLight")
		light.Color = hamster.Color
		light.Range = if hamster.Tier == 6 then 14 else 10
		light.Brightness = 1.5
		light.Parent = body
		if hamster.Tier == 6 then
			local halo = ball("Halo", 1.7, Vector3.new(0.15, 0.7, 0), hamster.Color, Enum.Material.ForceField)
			halo.Transparency = 0.3
		end
	end
	model.Parent = parent
	return model
end

local function makeCrate(partId: string): Model
	local part = Config.GetPart(partId)
	local model = Instance.new("Model")
	model.Name = "Crate"
	local flat = part ~= nil and part.Kind == "Rack"
	local size = if flat then Vector3.new(2, 0.7, 1.8) else Vector3.new(1.8, 1.1, 1.5)
	local box = makePart("Box", size, CFrame.new(), COLORS.Cardboard, Enum.Material.Cardboard, model)
	box.CanCollide = false
	box.CanTouch = false
	model.PrimaryPart = box
	local color = if part then part.Color else COLORS.Blade
	decor(makePart("Band", Vector3.new(size.X + 0.04, size.Y * 0.4, size.Z + 0.04), CFrame.new(), color, nil, model))
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Top
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.Parent = box
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextColor3 = Color3.fromRGB(40, 30, 20)
	label.Text = if part then part.Name else partId
	label.Rotation = 90 -- reads the right way up from the spawn side of the pallet
	label.Parent = gui
	local hamster = Config.GetHamster(partId)
	if hamster then
		-- Hamsters travel in an open box, peeking over the edge
		local pet = makeHamster(hamster, CFrame.new(0, size.Y / 2 - 0.35, 0) * CFrame.Angles(0, -math.pi / 2, 0), model)
		pet:ScaleTo(0.8)
	end
	return model
end

local function palletSpot(plot: Plot, index: number): CFrame
	local d = Config.Build.Depot
	local layer = (index - 1) // 12 -- a bigger pallet stacks crates on top of each other
	local col = (index - 1) % 4
	local row = ((index - 1) % 12) // 4
	return plot.Origin * CFrame.new(d.X - 3.15 + col * 2.1, 1.4 + layer * 1.15, d.Z - 2.1 + row * 2.1)
end

function PlotService.RenderStock(plot: Plot, stock: { string })
	plot.Stock:ClearAllChildren()
	for i, partId in stock do
		local crate = makeCrate(partId)
		local box = crate.PrimaryPart :: BasePart
		crate:SetAttribute("Kind", "Crate")
		crate:SetAttribute("Owner", plot.Owner.UserId)
		crate:SetAttribute("Slot", tostring(i))
		crate:SetAttribute("PartId", partId)
		crate:PivotTo(palletSpot(plot, i) * CFrame.new(0, box.Size.Y / 2, 0))
		crate.Parent = plot.Stock
	end
end

-- The stack of boxes on the player's back.
function PlotService.RenderCarry(character: Model?, carry: { string })
	if not character then
		return
	end
	local old = character:FindFirstChild("CarryStack")
	if old then
		old:Destroy()
	end
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root or #carry == 0 then
		return
	end
	local stack = Instance.new("Model")
	stack.Name = "CarryStack"
	local y = -1
	for _, partId in carry do
		local crate = makeCrate(partId)
		crate:ScaleTo(0.55)
		local box = crate.PrimaryPart :: BasePart
		crate:PivotTo(root.CFrame * CFrame.new(0, y + box.Size.Y / 2, 0.55 + box.Size.Z / 2))
		y += box.Size.Y + 0.03
		for _, d in crate:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = false
				d.Massless = true
				d.CanCollide = false
				d.CanQuery = false
				d.CanTouch = false
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = root
				weld.Part1 = d
				weld.Parent = d
			end
		end
		crate.Parent = stack
	end
	stack.Parent = character
end

-- ── Racks ────────────────────────────────────────────────────────────────

local function beam(a0: Attachment, a1: Attachment, color: Color3, width: number, curve0: number, curve1: number, parent: Instance): Beam
	local b = Instance.new("Beam")
	b.Attachment0 = a0
	b.Attachment1 = a1
	b.Color = ColorSequence.new(color)
	b.Width0 = width
	b.Width1 = width
	b.Segments = 14
	b.CurveSize0 = curve0
	b.CurveSize1 = curve1
	b.FaceCamera = true
	b.LightInfluence = 0
	b.Transparency = NumberSequence.new(0)
	b.Parent = parent
	return b
end
PlotService.Beam = beam

local function billboard(adornee: BasePart, text: string, color: Color3): BillboardGui
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(170, 28)
	gui.StudsOffset = Vector3.new(0, 5.5, 0)
	gui.MaxDistance = 70
	gui.Adornee = adornee
	gui.Parent = adornee
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.TextStrokeTransparency = 0.3
	label.Text = text
	label.TextColor3 = color
	label.Parent = gui
	return gui
end

-- A flat-pack kit that grows into a frame as you assemble it
local function renderKit(plot: Plot, model: Model, base: CFrame, rack: Config.Rack)
	local steps = Config.Build.AssembleSteps
	local hit = makePart("Body", Vector3.new(4, 8, 3), base * CFrame.new(0, 4, 0), COLORS.RackBody, nil, model)
	hit.Transparency = 1
	hit.CanCollide = false
	hit.CanTouch = false
	hit.CastShadow = false
	model.PrimaryPart = hit
	makePart("Box", Vector3.new(4.2, 0.6, 3.2), base * CFrame.new(0, 0.3, 0), COLORS.Cardboard, Enum.Material.Cardboard, model).CanQuery = false
	local height = 8 * rack.Progress / steps
	if height > 0 then
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				decor(makePart("Post", Vector3.new(0.3, height, 0.3), base * CFrame.new(sx * 1.85, 0.6 + height / 2, sz * 1.35), COLORS.RackFrame, Enum.Material.Metal, model))
			end
		end
		for level = 1, rack.Progress do
			local y = 0.6 + 8 * level / steps - 0.15
			decor(makePart("Brace", Vector3.new(4, 0.2, 0.2), base * CFrame.new(0, y, -1.35), COLORS.RackFrame, Enum.Material.Metal, model))
			decor(makePart("Brace", Vector3.new(4, 0.2, 0.2), base * CFrame.new(0, y, 1.35), COLORS.RackFrame, Enum.Material.Metal, model))
		end
	end
	billboard(hit, `HOLD TO ASSEMBLE {rack.Progress}/{steps}`, COLORS.PadLine)
end

-- Draws a floor cable for `kind` ("Power"/"Net"). state 2 = plugged into
-- `port`, state 1 = lying loose in front of the rack.
local function renderRun(plot: Plot, model: Model, kind: string, slot: number, state: number, port: Attachment?)
	local color = if kind == "Power" then COLORS.Power else COLORS.Cable
	local route = Config.CableRoute(kind, slot)
	local thickness = 0.2
	local first: BasePart? = nil
	for i = 2, #route do
		local a = (plot.Origin * CFrame.new(route[i - 1])).Position
		local b = (plot.Origin * CFrame.new(route[i])).Position
		local length = (b - a).Magnitude
		local seg = decor(makePart("Cable", Vector3.new(thickness, thickness, length + thickness), CFrame.lookAt((a + b) / 2, b), color, nil, model))
		first = first or seg
	end
	-- Riser into the back of the core / breaker
	local source = if kind == "Power" then plot.BreakerPlug else plot.CorePlug
	local last = (plot.Origin * CFrame.new(route[#route])).Position
	local top = Vector3.new(last.X, source.WorldPosition.Y, last.Z)
	decor(makePart("Cable", Vector3.new(thickness, (top - last).Magnitude + thickness, thickness), CFrame.new((top + last) / 2), color, nil, model))
	decor(makePart("Cable", Vector3.new(thickness, thickness, math.abs(source.WorldPosition.Z - top.Z) + thickness), CFrame.new((top + source.WorldPosition) / 2), color, nil, model))

	local start = (plot.Origin * CFrame.new(route[1])).Position
	if state == 2 and port and first then
		local floorEnd = Instance.new("Attachment")
		floorEnd.Name = "FloorEnd"
		floorEnd.Parent = first
		floorEnd.WorldCFrame = CFrame.new(start) * CFrame.Angles(0, 0, -math.pi / 2) -- X axis down
		beam(port, floorEnd, color, thickness, 1.1, 1.4, first)
	else
		-- Unplugged: the connector lies on the floor waiting to be pushed back in
		local loose = decor(makePart("LoosePlug", Vector3.new(0.4, 0.3, 0.7), CFrame.new(start + Vector3.new(0, 0.05, 0.4)) * CFrame.Angles(0, 0.5, 0), COLORS.Offline, Enum.Material.Neon, model))
		CollectionService:AddTag(loose, "WarnBlink")
	end
end

function PlotService.RenderRack(plot: Plot, slot: string, rack: Config.Rack)
	local existing = plot.Racks[slot]
	if existing then
		existing:Destroy()
	end
	if not plot.Pads[slot] then
		makePad(plot, slot)
	end
	local pad = plot.Pads[slot]
	hidePad(pad)

	local status = Config.RackStatus(rack)
	local model = Instance.new("Model")
	model.Name = "Rack_" .. slot
	model:SetAttribute("Kind", "Rack")
	model:SetAttribute("Owner", plot.Owner.UserId)
	model:SetAttribute("Slot", slot)
	model:SetAttribute("Built", rack.Built)
	model:SetAttribute("Progress", rack.Progress)
	model:SetAttribute("Online", status.Online)

	-- Racks face +Z (toward spawn) so you see the bays as you walk the rows
	local base = pad.CFrame * CFrame.new(0, -0.02, 0)
	if not rack.Built then
		renderKit(plot, model, base, rack)
		model.Parent = plot.Model
		plot.Racks[slot] = model
		return
	end

	local owner = plot.Owner
	local bodyCFrame = base * CFrame.new(0, 4, 0)
	local body = makePart("Body", Vector3.new(4, 8, 3), bodyCFrame, COLORS.RackBody, Enum.Material.Metal, model)
	model.PrimaryPart = body

	-- Frame posts and top/bottom caps
	for _, sx in { -1, 1 } do
		decor(makePart("Post", Vector3.new(0.3, 8.2, 0.3), bodyCFrame * CFrame.new(sx * 1.95, 0, 1.45), COLORS.RackFrame, Enum.Material.Metal, model))
	end
	decor(makePart("Cap", Vector3.new(4.3, 0.3, 3.3), bodyCFrame * CFrame.new(0, 4.1, 0), COLORS.RackFrame, Enum.Material.Metal, model))
	decor(makePart("Plinth", Vector3.new(4.3, 0.4, 3.3), bodyCFrame * CFrame.new(0, -3.85, 0), COLORS.RackFrame, Enum.Material.Metal, model))
	decor(makePart("Status", Vector3.new(3.6, 0.15, 0.1), bodyCFrame * CFrame.new(0, 4.1, 1.67), if status.Online then COLORS.Online else COLORS.Offline, Enum.Material.Neon, model))

	local plugs: { [string]: Attachment } = {}
	local idle = 0

	for _, bay in Config.Bays do
		local state = rack.Bays[bay.Id]
		local h = bay.Height
		-- The dark opening with its rails. Empty bays are click targets.
		local opening = makePart("Opening_" .. bay.Id, Vector3.new(3.5, h - 0.06, 0.08), bodyCFrame * CFrame.new(0, bay.Y, 1.52), if state then COLORS.Opening else COLORS.EmptyBay, nil, model)
		decor(makePart("Shelf", Vector3.new(3.6, 0.07, 0.14), bodyCFrame * CFrame.new(0, bay.Y + h / 2, 1.55), COLORS.RackFrame, Enum.Material.Metal, model))
		for _, sx in { -1, 1 } do
			decor(makePart("Rail", Vector3.new(0.08, h * 0.5, 0.06), bodyCFrame * CFrame.new(sx * 1.62, bay.Y, 1.58), COLORS.RackFrame, Enum.Material.Metal, model))
		end
		if not state then
			target(opening, "Bay", owner, slot)
			opening:SetAttribute("Bay", bay.Id)
			opening:SetAttribute("PartId", "")
			opening:SetAttribute("Seated", false)
			continue
		end
		decor(opening)

		local part = Config.GetPart(state.Id) :: Config.Part
		local out = if state.Seated then 0 else Config.Build.SlideOut
		local sledCFrame = bodyCFrame * CFrame.new(0, bay.Y, 0.34 + out)
		local sled = Instance.new("Model")
		sled.Name = "Bay_" .. bay.Id
		sled:SetAttribute("Kind", "Bay")
		sled:SetAttribute("Owner", owner.UserId)
		sled:SetAttribute("Slot", slot)
		sled:SetAttribute("Bay", bay.Id)
		sled:SetAttribute("PartId", state.Id)
		sled:SetAttribute("Seated", state.Seated)
		CollectionService:AddTag(sled, "Sled")
		local chassis = makePart("Sled", Vector3.new(3.4, h - 0.14, 2.6), sledCFrame, COLORS.Blade, Enum.Material.Metal, sled)
		chassis.CanCollide = false
		chassis.CanTouch = false
		sled.PrimaryPart = chassis
		local front = sledCFrame * CFrame.new(0, 0, 1.3)
		-- A coloured lid, so a part sticking out of its bay is easy to spot
		decor(makePart("Lid", Vector3.new(3.1, 0.05, 2.3), sledCFrame * CFrame.new(0, (h - 0.14) / 2, 0), part.Color:Lerp(Color3.new(0, 0, 0), 0.45), nil, sled))
		decor(makePart("Handle", Vector3.new(1.1, 0.1, 0.22), front * CFrame.new(-0.45, h * 0.26, 0.1), COLORS.RackFrame, Enum.Material.Metal, sled))

		local working = status.Online and state.Seated
		if bay.Kind == "Gpu" then
			working = working and rack.Patch[bay.Id] ~= nil
			if not working then
				idle += 1
			end
			local strip = decor(makePart("Strip", Vector3.new(1.9, 0.16, 0.05), front * CFrame.new(-0.35, -h * 0.24, 0.03), part.Color, Enum.Material.Neon, sled))
			-- Stranger hardware looks stranger: a glowing core, then light, then a field that won't sit still
			local gpu = Config.GetGpu(part.Id)
			local tier = if gpu then gpu.Tier else 1
			if tier >= 4 then
				local orb = decor(makePart("Orb", Vector3.one * math.min(0.3 + tier * 0.035, 0.62), front * CFrame.new(0.15, h * 0.08, 0.1), part.Color, Enum.Material.Neon, sled)) :: Part
				orb.Shape = Enum.PartType.Ball
				orb.Transparency = if working then 0 else 0.6
			end
			if tier >= 6 and working then
				local light = Instance.new("PointLight")
				light.Color = part.Color
				light.Range = 6 + tier
				light.Brightness = 0.8
				light.Parent = strip
			end
			if tier >= 8 then
				local field = decor(makePart("Field", Vector3.new(3.3, h + 0.1, 0.5), front * CFrame.new(0, 0, 0.2), part.Color, Enum.Material.ForceField, sled))
				field.Transparency = if tier >= 10 then 0 else 0.4
			end
		elseif bay.Kind == "Psu" then
			local fan = decor(makePart("Fan", Vector3.new(0.06, 0.62, 0.62), front * CFrame.new(0.9, 0, 0.03) * CFrame.Angles(0, math.pi / 2, 0), COLORS.RackFrame, Enum.Material.Metal, sled)) :: Part
			fan.Shape = Enum.PartType.Cylinder
			decor(makePart("Strip", Vector3.new(0.9, 0.14, 0.05), front * CFrame.new(-0.2, -h * 0.24, 0.03), part.Color, Enum.Material.Neon, sled))
		else
			decor(makePart("Strip", Vector3.new(0.7, 0.12, 0.05), front * CFrame.new(-0.6, -h * 0.26, 0.03), part.Color, Enum.Material.Neon, sled))
		end
		local ledColor = if working then COLORS.Online elseif state.Seated then COLORS.Amber else COLORS.Off
		local led = decor(makePart("Led", Vector3.new(0.18, 0.18, 0.05), front * CFrame.new(-1.5, h * 0.26, 0.03), ledColor, Enum.Material.Neon, sled))
		if working then
			CollectionService:AddTag(led, "BlinkLed")
		end

		-- Sockets on this part's faceplate
		for _, port in Config.Ports do
			if port.Bay == bay.Id then
				local portState = 0
				local color = Color3.fromRGB(150, 155, 165)
				if port.Cable == "Power" then
					portState = rack.Power
					color = COLORS.Power
				elseif port.Cable == "Net" then
					portState = rack.Net
					color = COLORS.Cable
				elseif port.Index then
					color = PATCH_COLORS[port.Index]
					for _, used in rack.Patch do
						if used == port.Index then
							portState = 2
						end
					end
				elseif rack.Patch[port.Id] then
					portState = 2
				end
				local socket = makePart("Port_" .. port.Id, Vector3.new(0.4, 0.4, 0.12), front * CFrame.new(port.X, 0, 0.06), color, nil, sled)
				target(socket, "Port", owner, slot)
				socket:SetAttribute("Port", port.Id)
				socket:SetAttribute("Cable", port.Cable)
				socket:SetAttribute("State", portState)
				decor(makePart("Hole", Vector3.new(0.2, 0.2, 0.04), front * CFrame.new(port.X, 0, 0.13), COLORS.Opening, nil, sled))
				plugs[port.Id] = plug(socket, CFrame.new(0, 0, 0.08) * OUT_FRONT)
			end
		end
		sled.Parent = model
	end

	-- Patch cables between GPU ports and switch ports. One end may be missing
	-- (GPU stolen, switch pulled): the cable then dangles until it's back.
	for bayId, index in rack.Patch do
		local gpuPlug = plugs[bayId]
		local switchPlug = plugs["S" .. index]
		local color = PATCH_COLORS[index] or PATCH_COLORS[1]
		if gpuPlug and switchPlug then
			beam(gpuPlug, switchPlug, color, 0.11, 0.6, -0.6, body)
		elseif gpuPlug or switchPlug then
			local from = (gpuPlug or switchPlug) :: Attachment
			local dangle = Instance.new("Attachment")
			dangle.Name = "Dangle"
			dangle.Parent = body
			dangle.WorldCFrame = CFrame.new(from.WorldPosition + bodyCFrame:VectorToWorldSpace(Vector3.new(0.15, -1.1, 0.35))) * CFrame.Angles(0, 0, -math.pi / 2)
			beam(from, dangle, color, 0.11, 0.5, 0.5, body)
		end
	end

	-- Power and network runs across the floor
	local slotNumber = tonumber(slot) :: number
	if rack.Power > 0 then
		renderRun(plot, model, "Power", slotNumber, rack.Power, plugs.Power)
	end
	if rack.Net > 0 then
		renderRun(plot, model, "Net", slotNumber, rack.Net, plugs.Uplink)
	end

	if status.Online then
		local text = `+{Format.Money(status.Income)}/s`
		if idle > 0 then
			billboard(body, `{text}  ({idle} GPU{if idle == 1 then "" else "s"} idle)`, COLORS.Amber)
		else
			billboard(body, text, COLORS.Online)
		end
	else
		billboard(body, status.Text, COLORS.Offline)
	end

	model.Parent = plot.Model
	plot.Racks[slot] = model
end

-- ── Hamster wheels ───────────────────────────────────────────────────────

local WHEEL_RADIUS = 2.4
local WHEEL_AXLE_Y = 3.25
local WHEEL_METAL = Color3.fromRGB(190, 195, 205)

local function makeWheelPad(plot: Plot, key: string)
	local x, z = Config.WheelPosition(Config.WheelIndex(key) :: number)
	local cf = plot.Origin * CFrame.new(x, 1.02, z)
	local pad = makePart("WheelPad" .. key, Vector3.new(6, 0.05, 4), cf, COLORS.Power, Enum.Material.SmoothPlastic, plot.Model)
	pad.Transparency = 0.92
	pad.CanCollide = false
	pad.CastShadow = false
	pad:SetAttribute("Kind", "WheelPad")
	pad:SetAttribute("Owner", plot.Owner.UserId)
	pad:SetAttribute("Slot", key)
	for _, line in
		{
			{ Vector3.new(6, 0.06, 0.25), CFrame.new(0, 0, -2) },
			{ Vector3.new(6, 0.06, 0.25), CFrame.new(0, 0, 2) },
			{ Vector3.new(0.25, 0.06, 4), CFrame.new(-3, 0, 0) },
			{ Vector3.new(0.25, 0.06, 4), CFrame.new(3, 0, 0) },
		}
	do
		decor(makePart("Outline", line[1], cf * line[2], COLORS.Power, Enum.Material.SmoothPlastic, pad))
	end
	plot.WheelPads[key] = pad
end

function PlotService.RefreshWheelPads(plot: Plot, wheels: { [string]: any })
	for i = 1, Config.WheelPadCount(wheels) do
		local key = "W" .. i
		if not plot.WheelPads[key] then
			makeWheelPad(plot, key)
		end
		if wheels[key] then
			hidePad(plot.WheelPads[key])
		end
	end
end

-- The breaker's sign shows how much of the supply is in use
function PlotService.RenderPower(plot: Plot, draw: number, supply: number)
	local over = draw > supply
	plot.BreakerLabel.Text = `POWER\n{Format.Watts(draw)} / {Format.Watts(supply)}{if over then "  SHORT" else ""}`
	plot.BreakerLabel.TextColor3 = if over then COLORS.Offline else COLORS.Power
end

local function renderWheelRun(plot: Plot, model: Model, index: number, port: Attachment)
	local route = Config.WheelCableRoute(index)
	local thickness = 0.2
	local first: BasePart? = nil
	for i = 2, #route do
		local a = (plot.Origin * CFrame.new(route[i - 1])).Position
		local b = (plot.Origin * CFrame.new(route[i])).Position
		local seg = decor(makePart("Cable", Vector3.new(thickness, thickness, (b - a).Magnitude + thickness), CFrame.lookAt((a + b) / 2, b), COLORS.Power, nil, model))
		first = first or seg
	end
	-- Riser into the side of the breaker
	local last = (plot.Origin * CFrame.new(route[#route])).Position
	local inlet = plot.BreakerSide.WorldPosition
	local top = Vector3.new(last.X, inlet.Y, last.Z)
	decor(makePart("Cable", Vector3.new(thickness, (top - last).Magnitude + thickness, thickness), CFrame.new((top + last) / 2), COLORS.Power, nil, model))
	if first then
		local floorEnd = Instance.new("Attachment")
		floorEnd.Name = "FloorEnd"
		floorEnd.Parent = first
		floorEnd.WorldCFrame = CFrame.new((plot.Origin * CFrame.new(route[1])).Position) * CFrame.Angles(0, 0, -math.pi / 2)
		beam(port, floorEnd, COLORS.Power, thickness, 0.8, 0.8, first)
	end
end

function PlotService.RenderWheel(plot: Plot, key: string, wheel: Config.Wheel)
	local index = Config.WheelIndex(key) :: number
	local existing = plot.Wheels[key]
	if existing then
		existing:Destroy()
	end
	if not plot.WheelPads[key] then
		makeWheelPad(plot, key)
	end
	hidePad(plot.WheelPads[key])

	local hamster = Config.GetHamster(wheel.Hamster)
	local owner = plot.Owner
	local model = Instance.new("Model")
	model.Name = "Wheel_" .. key
	model:SetAttribute("Kind", "Wheel")
	model:SetAttribute("Owner", owner.UserId)
	model:SetAttribute("Slot", key)
	model:SetAttribute("Built", wheel.Built)
	model:SetAttribute("Progress", wheel.Progress)
	model:SetAttribute("Hamster", wheel.Hamster or "")
	model:SetAttribute("Cable", wheel.Cable)

	local x, z = Config.WheelPosition(index)
	local base = plot.Origin * CFrame.new(x, 1, z)
	local centre = base * CFrame.new(0, WHEEL_AXLE_Y, 0)
	local hit = makePart("Body", Vector3.new(5.4, 6, 2.4), base * CFrame.new(0, 3, 0), COLORS.RackBody, nil, model)
	hit.Transparency = 1
	hit.CanTouch = false
	hit.CastShadow = false
	hit.CanCollide = wheel.Built
	model.PrimaryPart = hit

	local steps = Config.Power.AssembleSteps
	if not wheel.Built then
		makePart("Box", Vector3.new(4.6, 0.5, 2.6), base * CFrame.new(0, 0.25 + (if wheel.Progress >= 1 then 0.3 else 0), 0), COLORS.Cardboard, Enum.Material.Cardboard, model).CanQuery = false
	end
	if wheel.Built or wheel.Progress >= 1 then
		decor(makePart("Base", Vector3.new(5.6, 0.3, 3), base * CFrame.new(0, 0.15, 0), COLORS.RackFrame, Enum.Material.Metal, model))
	end
	if wheel.Built or wheel.Progress >= 2 then
		for _, sz in { -1.15, 1.15 } do
			for _, sx in { -1.7, 1.7 } do
				local foot = (base * CFrame.new(sx, 0.3, sz)).Position
				local top = (centre * CFrame.new(0, 0, sz)).Position
				decor(makePart("Leg", Vector3.new(0.25, 0.25, (top - foot).Magnitude), CFrame.lookAt((foot + top) / 2, top), COLORS.RackFrame, Enum.Material.Metal, model))
			end
		end
		local axle = decor(makePart("Axle", Vector3.new(2.7, 0.35, 0.35), centre * CFrame.Angles(0, math.pi / 2, 0), COLORS.RackBody, Enum.Material.Metal, model))
		axle.Shape = Enum.PartType.Cylinder
	end
	if not wheel.Built then
		billboard(hit, `HOLD TO ASSEMBLE {wheel.Progress}/{steps}`, COLORS.PadLine).StudsOffset = Vector3.new(0, 3.4, 0)
		model.Parent = plot.Model
		plot.Wheels[key] = model
		return
	end

	-- The part that spins (client/WheelAnimator turns it)
	local spinner = Instance.new("Model")
	spinner.Name = "Spinner"
	local hub = decor(makePart("Hub", Vector3.new(0.6, 0.6, 0.6), centre * CFrame.new(0, 0, -0.85), COLORS.Power, Enum.Material.Metal, spinner))
	spinner.PrimaryPart = hub
	local slats = 18
	local chord = 2 * math.pi * WHEEL_RADIUS / slats + 0.05
	for i = 0, slats - 1 do
		local angle = i / slats * 2 * math.pi
		local color = if i % 3 == 0 then COLORS.Power else WHEEL_METAL
		decor(makePart("Slat", Vector3.new(chord, 0.22, 1.8), centre * CFrame.Angles(0, 0, angle) * CFrame.new(WHEEL_RADIUS, 0, 0) * CFrame.Angles(0, 0, math.pi / 2), color, Enum.Material.Metal, spinner))
	end
	for i = 0, 2 do
		decor(makePart("Spoke", Vector3.new(WHEEL_RADIUS * 2, 0.2, 0.12), centre * CFrame.new(0, 0, -0.85) * CFrame.Angles(0, 0, i * math.pi / 3), WHEEL_METAL, Enum.Material.Metal, spinner))
	end
	spinner.WorldPivot = centre
	spinner:SetAttribute("Spin", if hamster then hamster.Spin else 0)
	spinner.Parent = model
	CollectionService:AddTag(spinner, "HamsterSpin")

	if hamster then
		local pet = makeHamster(hamster, centre * CFrame.new(0, -WHEEL_RADIUS + 0.06, 0.1), model)
		pet:SetAttribute("Spin", hamster.Spin)
		CollectionService:AddTag(pet, "HamsterRun")
	end

	-- Generator with the socket the breaker cable plugs into
	local live = hamster ~= nil and wheel.Cable == 2
	local generator = decor(makePart("Generator", Vector3.new(1.4, 1.2, 1.6), base * CFrame.new(2.1, 0.9, 0.6), Color3.fromRGB(235, 190, 50), Enum.Material.Metal, model))
	decor(makePart("Belt", Vector3.new(0.12, 2.3, 0.3), generator.CFrame * CFrame.new(-0.95, 1.25, -0.6) * CFrame.Angles(0, 0, 0.72), COLORS.RackBody, nil, model))
	decor(makePart("Lamp", Vector3.new(0.4, 0.3, 0.4), generator.CFrame * CFrame.new(0, 0.75, 0), if live then COLORS.Online else COLORS.Off, Enum.Material.Neon, model))
	local socket = makePart("Port_Out", Vector3.new(0.5, 0.5, 0.12), generator.CFrame * CFrame.new(0, 0, 0.86), if wheel.Cable == 2 then COLORS.Power else COLORS.Amber, nil, model)
	target(socket, "WheelPort", owner, key)
	socket:SetAttribute("State", wheel.Cable)
	decor(makePart("Hole", Vector3.new(0.25, 0.25, 0.04), generator.CFrame * CFrame.new(0, 0, 0.93), COLORS.Opening, nil, model))
	local out = plug(socket, CFrame.new(0, 0, 0.08) * OUT_FRONT)
	if wheel.Cable == 2 then
		renderWheelRun(plot, model, index, out)
	end

	local text, color
	if not hamster then
		text, color = "NEEDS A HAMSTER", COLORS.Offline
	elseif wheel.Cable < 2 then
		text, color = "CONNECT TO BREAKER", COLORS.Amber
	else
		text, color = `{string.upper(hamster.Name)}\n+{Format.Watts(hamster.Watts)}`, COLORS.Online
	end
	local gui = billboard(hit, text, color)
	gui.StudsOffset = Vector3.new(0, 3.8, 0)
	gui.Size = UDim2.fromOffset(190, 40)

	model.Parent = plot.Model
	plot.Wheels[key] = model
end

-- The attachment a cable plugs into: "Core", "Breaker", or a port on a rack.
function PlotService.FindPlug(plot: Plot, where: string, portId: string?): Attachment?
	if where == "Core" then
		return plot.CorePlug
	elseif where == "Breaker" then
		return plot.BreakerPlug
	end
	local model = plot.Racks[where] or plot.Wheels[where]
	local socket = if model and portId then model:FindFirstChild("Port_" .. portId, true) else nil
	return if socket then socket:FindFirstChild("Plug") :: Attachment? else nil
end

function PlotService.FindBay(plot: Plot, slot: string, bayId: string): Instance?
	local model = plot.Racks[slot]
	return if model then model:FindFirstChild("Bay_" .. bayId) else nil
end

return PlotService
