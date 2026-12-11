--!strict
-- Now and then a skeleton sprints across the warehouse in front of you and is
-- gone into the fog. It does nothing. Only you see yours.
-- Studio testing: set this script's "Run" attribute to true to send one now.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any

local player = Players.LocalPlayer
local BONE = Color3.fromRGB(235, 232, 215)
local running = false

local function bone(name: string, size: Vector3, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = BONE
	part.Material = Enum.Material.SmoothPlastic
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Parent = parent
	return part
end

local function run()
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local camera = Workspace.CurrentCamera
	if running or not root or not camera then
		return
	end
	running = true

	local model = Instance.new("Model")
	model.Name = "Skeleton"
	local skull = bone("Skull", Vector3.new(1.3, 1.3, 1.3), model)
	local jaw = bone("Jaw", Vector3.new(0.9, 0.35, 0.9), model)
	local spine = bone("Spine", Vector3.new(0.35, 2.1, 0.35), model)
	local ribs = {}
	for i = 1, 3 do
		ribs[i] = bone("Rib", Vector3.new(1.7 - i * 0.2, 0.22, 0.8), model)
	end
	local hips = bone("Hips", Vector3.new(1.3, 0.35, 0.6), model)
	local armL, armR = bone("ArmL", Vector3.new(0.3, 2, 0.3), model), bone("ArmR", Vector3.new(0.3, 2, 0.3), model)
	local legL, legR = bone("LegL", Vector3.new(0.35, 2.3, 0.35), model), bone("LegR", Vector3.new(0.35, 2.3, 0.35), model)
	for _, side in { -0.3, 0.3 } do
		local eye = bone("Eye", Vector3.new(0.3, 0.3, 0.1), model)
		eye.Color = Color3.new(0, 0, 0)
		local weld = Instance.new("WeldConstraint")
		eye.CFrame = skull.CFrame * CFrame.new(side, 0.1, -0.63)
		eye.Anchored = false
		weld.Part0, weld.Part1 = skull, eye
		weld.Parent = eye
	end
	model.Parent = Workspace

	-- Straight across your view, a little way in front of you
	local look = camera.CFrame.LookVector * Vector3.new(1, 0, 1)
	look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
	local right = Vector3.new(-look.Z, 0, look.X)
	if math.random() < 0.5 then
		right = -right
	end
	local floorY = root.Position.Y - 3
	local mid = Vector3.new(root.Position.X, floorY, root.Position.Z) + look * 38
	local half = 170
	local from, to = mid - right * half, mid + right * half
	local duration = (half * 2) / Config.Skeleton.Speed
	local facing = CFrame.lookAt(from, to)

	local started = os.clock()
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		local t = os.clock() - started
		if t >= duration or not model.Parent then
			conn:Disconnect()
			model:Destroy()
			running = false
			return
		end
		local stride = math.sin(t * 16)
		local bob = math.abs(math.cos(t * 16)) * 0.35
		-- hips sit a leg's length off the floor; it leans into the sprint
		local body = facing + right * (Config.Skeleton.Speed * t)
		body = body * CFrame.new(0, 2.4 + bob, 0) * CFrame.Angles(math.rad(-14), 0, 0)
		hips.CFrame = body
		spine.CFrame = body * CFrame.new(0, 1.1, 0)
		for i, rib in ribs do
			rib.CFrame = body * CFrame.new(0, 2.1 - (i - 1) * 0.45, 0)
		end
		skull.CFrame = body * CFrame.new(0, 2.95, -0.1) * CFrame.Angles(0, math.sin(t * 3) * 0.5, 0)
		jaw.CFrame = skull.CFrame * CFrame.new(0, -0.75 - math.abs(math.sin(t * 22)) * 0.2, -0.1)
		-- arms flail overhead, legs pump
		armL.CFrame = body * CFrame.new(-1, 2.1, 0) * CFrame.Angles(math.rad(150) + stride * 0.6, 0, math.rad(-12)) * CFrame.new(0, -1, 0)
		armR.CFrame = body * CFrame.new(1, 2.1, 0) * CFrame.Angles(math.rad(150) - stride * 0.6, 0, math.rad(12)) * CFrame.new(0, -1, 0)
		legL.CFrame = body * CFrame.new(-0.4, 0, 0) * CFrame.Angles(stride * 0.9, 0, 0) * CFrame.new(0, -1.15, 0)
		legR.CFrame = body * CFrame.new(0.4, 0, 0) * CFrame.Angles(-stride * 0.9, 0, 0) * CFrame.new(0, -1.15, 0)
	end)
end

script:GetAttributeChangedSignal("Run"):Connect(function()
	if script:GetAttribute("Run") then
		script:SetAttribute("Run", nil)
		run()
	end
end)

while true do
	task.wait(Config.Skeleton.CheckEvery)
	if math.random() < Config.Skeleton.Chance then
		run()
	end
end
