--!strict
-- Makes the white void feel endless: thin black tile lines on the floor and
-- ceiling are drawn locally in a window around the camera and slide along
-- with it (snapped to the tile grid), so the tiling never runs out.
-- Also blinks rack LEDs.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any

local player = Players.LocalPlayer
local W = Config.Warehouse

local TILE = 8 -- tile size in studs
local LINE_WIDTH = 0.12
local RADIUS = 240 -- fog fully whites out before this
local LINES = math.ceil(RADIUS * 2 / TILE) + 1
local LINE_LENGTH = RADIUS * 2 + TILE * 2
local FLOOR_Y = 1 + 0.005
local CEILING_Y = 1 + W.CeilingHeight - 0.005
local LINE_COLOR = Color3.fromRGB(0, 0, 0)

local folder = Instance.new("Folder")
folder.Name = "TileGrid"

local function line(size: Vector3): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.Size = size
	p.Color = LINE_COLOR
	p.Material = Enum.Material.SmoothPlastic
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = folder
	return p
end

-- For each surface: one set of lines running along X, one along Z
type LineSet = { Parts: { Part }, AlongX: boolean, Y: number }
local sets: { LineSet } = {}
for _, y in { FLOOR_Y, CEILING_Y } do
	for _, alongX in { true, false } do
		local set: LineSet = { Parts = {}, AlongX = alongX, Y = y }
		for _ = 1, LINES do
			local size = if alongX
				then Vector3.new(LINE_LENGTH, 0.01, LINE_WIDTH)
				else Vector3.new(LINE_WIDTH, 0.01, LINE_LENGTH)
			table.insert(set.Parts, line(size))
		end
		table.insert(sets, set)
	end
end

-- A white box around the camera, just inside the grid's reach. Fog paints it
-- pure white, so the horizon never shows sky, whatever the draw distance.
local VEIL = RADIUS - 8
local veil: { Part } = {}
for _, spec in
	{
		{ Vector3.new(VEIL * 2, W.CeilingHeight, 1), Vector3.new(0, 0, -VEIL) },
		{ Vector3.new(VEIL * 2, W.CeilingHeight, 1), Vector3.new(0, 0, VEIL) },
		{ Vector3.new(1, W.CeilingHeight, VEIL * 2), Vector3.new(-VEIL, 0, 0) },
		{ Vector3.new(1, W.CeilingHeight, VEIL * 2), Vector3.new(VEIL, 0, 0) },
	}
do
	local p = line(spec[1])
	p.Color = Color3.new(1, 1, 1)
	p:SetAttribute("Offset", spec[2])
	table.insert(veil, p)
end
folder.Parent = Workspace

local function placeGrid(origin: Vector3, focus: Vector3)
	-- Snap the window centre to a tile corner (relative to the plot origin)
	local cx = origin.X + math.floor((focus.X - origin.X) / TILE) * TILE
	local cz = origin.Z + math.floor((focus.Z - origin.Z) / TILE) * TILE
	local half = math.floor(LINES / 2)
	for _, set in sets do
		for i, p in set.Parts do
			local offset = (i - 1 - half) * TILE
			if set.AlongX then
				p.CFrame = CFrame.new(cx, set.Y, cz + offset)
			else
				p.CFrame = CFrame.new(cx + offset, set.Y, cz)
			end
		end
	end
	local midY = 1 + W.CeilingHeight / 2
	for _, p in veil do
		local offset = p:GetAttribute("Offset") :: Vector3
		p.CFrame = CFrame.new(cx + offset.X, midY, cz + offset.Z)
	end
end

-- Re-snap whenever the camera crosses into a new tile
local lastKey = ""
task.spawn(function()
	while true do
		local origin = player:GetAttribute("PlotOrigin") :: Vector3?
		local camera = Workspace.CurrentCamera
		if origin and camera then
			local focus = camera.Focus.Position
			local key = `{math.floor(focus.X / TILE)},{math.floor(focus.Z / TILE)},{origin}`
			if key ~= lastKey then
				lastKey = key
				placeGrid(origin, focus)
			end
		end
		task.wait(0.1)
	end
end)

-- Blinking LEDs on racks and the network core
local ON = Color3.fromRGB(60, 255, 110)
local DIM = Color3.fromRGB(20, 80, 35)
local rng = Random.new()
task.spawn(function()
	while true do
		for _, led in CollectionService:GetTagged("BlinkLed") do
			if led:IsA("BasePart") and rng:NextNumber() < 0.35 then
				led.Color = if led.Color == ON then DIM else ON
			end
		end
		task.wait(0.12)
	end
end)
