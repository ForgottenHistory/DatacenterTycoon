--!strict
-- Builds each player's endless warehouse and renders their racks, GPUs and cables.
-- The tile grid lines are generated client-side around the camera
-- (see client/Environment), so only gameplay pieces live here.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Format)

export type Plot = {
	Index: number,
	Owner: Player,
	Origin: CFrame,
	Model: Model,
	Pads: { [string]: BasePart },
	Racks: { [string]: Model },
	SwitchAttachment: Attachment,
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
}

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

local function decor(part: BasePart)
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
end

local function buildWarehouse(plot: Plot)
	local o = plot.Origin
	local model = plot.Model
	local h = W.CeilingHeight

	-- Floor and ceiling: 3x3 tiles so they run past the fog in every direction
	for tx = -1, 1 do
		for tz = -1, 1 do
			local offset = CFrame.new(tx * TILE, 0, tz * TILE)
			makePart("Floor", Vector3.new(TILE, 1, TILE), o * offset * CFrame.new(0, 0.5, 0), COLORS.Floor, Enum.Material.SmoothPlastic, model)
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
	local coreAttachment = Instance.new("Attachment")
	coreAttachment.Name = "CablePort"
	-- Axis pointing up, so cables arc up out of the top
	coreAttachment.CFrame = CFrame.new(0, 4.5, 0) * CFrame.Angles(0, 0, math.rad(90))
	coreAttachment.Parent = core
	plot.SwitchAttachment = coreAttachment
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
		SwitchAttachment = nil :: any,
	}
	buildWarehouse(plot)
	model.Parent = plotsFolder
	owner:SetAttribute("PlotOrigin", plot.Origin.Position)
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

	local model = Instance.new("Model")
	model.Name = "Rack_" .. slot
	model:SetAttribute("Kind", "Rack")
	model:SetAttribute("Owner", plot.Owner.UserId)
	model:SetAttribute("Slot", slot)
	model:SetAttribute("Cabled", rack.Cabled)

	-- Racks face +Z (toward spawn) so you see the blades as you walk the rows
	local base = pad.CFrame * CFrame.new(0, -0.02, 0)
	local bodyCFrame = base * CFrame.new(0, 4, 0)
	local body = makePart("Body", Vector3.new(4, 8, 3), bodyCFrame, COLORS.RackBody, Enum.Material.Metal, model)
	model.PrimaryPart = body

	-- Frame posts and top/bottom caps
	for _, sx in { -1, 1 } do
		decor(makePart("Post", Vector3.new(0.3, 8.2, 0.3), bodyCFrame * CFrame.new(sx * 1.95, 0, 1.45), COLORS.RackFrame, Enum.Material.Metal, model))
	end
	decor(makePart("Cap", Vector3.new(4.3, 0.3, 3.3), bodyCFrame * CFrame.new(0, 4.1, 0), COLORS.RackFrame, Enum.Material.Metal, model))
	decor(makePart("Plinth", Vector3.new(4.3, 0.4, 3.3), bodyCFrame * CFrame.new(0, -3.85, 0), COLORS.RackFrame, Enum.Material.Metal, model))

	-- GPU blades: dark faceplate with a status strip in the GPU's colour
	for i = 1, Config.Rack.GpuSlots do
		local gpu = Config.GetGpu(rack.Gpus[i])
		local y = 2.6 - (i - 1) * 1.5
		decor(makePart("Blade" .. i, Vector3.new(3.4, 1.2, 0.15), bodyCFrame * CFrame.new(0, y, 1.55), COLORS.Blade, Enum.Material.Metal, model))
		if gpu then
			decor(makePart("Strip" .. i, Vector3.new(2.6, 0.18, 0.05), bodyCFrame * CFrame.new(-0.25, y - 0.3, 1.65), gpu.Color, Enum.Material.Neon, model))
			local led = makePart("Led" .. i, Vector3.new(0.18, 0.18, 0.05), bodyCFrame * CFrame.new(1.35, y + 0.3, 1.65), COLORS.Online, Enum.Material.Neon, model)
			decor(led)
			if rack.Cabled then
				CollectionService:AddTag(led, "BlinkLed")
			end
		end
	end

	-- Power/network status light on the cap
	decor(makePart(
		"Status",
		Vector3.new(3.6, 0.15, 0.1),
		bodyCFrame * CFrame.new(0, 3.75, 1.62),
		if rack.Cabled then COLORS.Online else COLORS.Offline,
		Enum.Material.Neon,
		model
	))

	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.fromOffset(130, 28)
	billboard.StudsOffset = Vector3.new(0, 5.5, 0)
	billboard.MaxDistance = 60
	billboard.Adornee = body
	billboard.Parent = body
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.TextStrokeTransparency = 0.3
	if rack.Cabled then
		label.Text = `+{Format.Money(Config.RackIncome(rack))}/s`
		label.TextColor3 = COLORS.Online
	else
		label.Text = "NO NETWORK"
		label.TextColor3 = COLORS.Offline
	end
	label.Parent = billboard

	if rack.Cabled then
		local port = Instance.new("Attachment")
		port.Name = "CablePort"
		-- Axis pointing up so the cable rises out of the rack top
		port.CFrame = CFrame.new(0, 4.25, 0) * CFrame.Angles(0, 0, math.rad(90))
		port.Parent = body
		local cable = Instance.new("Beam")
		cable.Name = "Cable"
		cable.Attachment0 = port
		cable.Attachment1 = plot.SwitchAttachment
		cable.Color = ColorSequence.new(COLORS.Cable)
		cable.Width0 = 0.25
		cable.Width1 = 0.25
		cable.Segments = 32
		cable.CurveSize0 = 10
		cable.CurveSize1 = -10 -- both ports point up; negative keeps the arc above the core
		cable.FaceCamera = true
		cable.Parent = body
	end

	model.Parent = plot.Model
	plot.Racks[slot] = model
end

return PlotService
