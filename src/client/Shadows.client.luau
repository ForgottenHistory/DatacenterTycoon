--!strict
-- Very rarely, tall dark figures stand far out in the fog and watch you. They
-- never move. Get close and they are gone. Only you see yours.
-- Studio testing: set this script's "Run" attribute to true to make some appear.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any
local S = Config.Shadows

local player = Players.LocalPlayer
local DARK = Color3.fromRGB(8, 8, 10)
local active = false

local function piece(size: Vector3, offset: CFrame, parent: Model): Part
	local part = Instance.new("Part")
	part.Size = size
	part.Color = DARK
	part.Material = Enum.Material.SmoothPlastic
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part:SetAttribute("Offset", offset)
	part.Parent = parent
	return part
end

-- A thin figure, a little too tall, arms hanging a little too low
local function figure(height: number): Model
	local model = Instance.new("Model")
	model.Name = "Shadow"
	local k = height / 9
	piece(Vector3.new(0.5, 4.2, 0.5) * k, CFrame.new(-0.45 * k, 2.1 * k, 0), model)
	piece(Vector3.new(0.5, 4.2, 0.5) * k, CFrame.new(0.45 * k, 2.1 * k, 0), model)
	piece(Vector3.new(1.7, 3, 0.7) * k, CFrame.new(0, 5.7 * k, 0), model)
	piece(Vector3.new(0.4, 4.4, 0.4) * k, CFrame.new(-1.1 * k, 5 * k, 0), model)
	piece(Vector3.new(0.4, 4.4, 0.4) * k, CFrame.new(1.1 * k, 5 * k, 0), model)
	local head = piece(Vector3.new(1.1, 1.3, 1.1) * k, CFrame.new(0, 8 * k, 0), model)
	head.Shape = Enum.PartType.Ball
	return model
end

local function place(model: Model, at: Vector3, toward: Vector3)
	local facing = CFrame.lookAt(at, Vector3.new(toward.X, at.Y, toward.Z))
	for _, part in model:GetChildren() do
		if part:IsA("BasePart") then
			part.CFrame = facing * (part:GetAttribute("Offset") :: CFrame)
		end
	end
end

local function appear()
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if active or not root then
		return
	end
	active = true

	local floorY = root.Position.Y - 3
	local angle = math.random() * math.pi * 2
	local distance = S.MinDistance + math.random() * (S.MaxDistance - S.MinDistance)
	local spot = Vector3.new(root.Position.X + math.cos(angle) * distance, floorY, root.Position.Z + math.sin(angle) * distance)
	local count = if math.random() < 0.7 then 1 else math.random(2, S.MaxGroup)
	local side = Vector3.new(-math.sin(angle), 0, math.cos(angle))

	local folder = Instance.new("Folder")
	folder.Name = "Shadows"
	local spots: { [Model]: Vector3 } = {}
	for i = 1, count do
		local model = figure(9 + math.random() * 2.5)
		local at = spot + side * ((i - (count + 1) / 2) * (6 + math.random() * 4)) + Vector3.new(math.cos(angle), 0, math.sin(angle)) * (math.random() * 8)
		spots[model] = at
		place(model, at, root.Position)
		model.Parent = folder
	end
	folder.Parent = Workspace

	local started = os.clock()
	local fading: number? = nil
	local conn: RBXScriptConnection
	conn = RunService.Heartbeat:Connect(function()
		local now = os.clock()
		local current = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not fading then
			local near = false
			if current then
				for model, at in spots do
					place(model, at, current.Position) -- they keep facing you
					local d = current.Position - at
					if Vector3.new(d.X, 0, d.Z).Magnitude <= S.VanishAt then
						near = true
					end
				end
			end
			if near or not current or now - started > S.Stay then
				fading = now
			end
			return
		end
		-- one blink of an eye and the fog is empty
		local alpha = math.clamp((now - fading) / 0.35, 0, 1)
		for _, d in folder:GetDescendants() do
			if d:IsA("BasePart") then
				d.Transparency = alpha
			end
		end
		if alpha >= 1 then
			conn:Disconnect()
			folder:Destroy()
			active = false
		end
	end)
end

script:GetAttributeChangedSignal("Run"):Connect(function()
	if script:GetAttribute("Run") then
		script:SetAttribute("Run", nil)
		appear()
	end
end)

while true do
	task.wait(S.CheckEvery)
	if math.random() < S.Chance then
		appear()
	end
end
