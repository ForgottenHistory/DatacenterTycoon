--!strict
-- Taking a turret's controls: walk up to a working gun and press E (or click
-- it with empty hands). It then points where you point and fires while you
-- hold click. E again, or walking away, lets go. The server does the shooting;
-- this only tells it where you are aiming.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any
local remotes = ReplicatedStorage:WaitForChild("Remotes")
local actionRemote = remotes:WaitForChild("Action") :: RemoteFunction
local aimRemote = remotes:WaitForChild("TurretAim") :: RemoteEvent

local player = Players.LocalPlayer
local D = Config.Defense

local gui = Instance.new("ScreenGui")
gui.Name = "TurretControl"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")
local hint = Instance.new("TextLabel")
hint.AnchorPoint = Vector2.new(0.5, 1)
hint.Position = UDim2.new(0.5, 0, 1, -236)
hint.Size = UDim2.fromOffset(0, 30)
hint.AutomaticSize = Enum.AutomaticSize.X
hint.BackgroundColor3 = Color3.fromRGB(20, 22, 28)
hint.BackgroundTransparency = 0.15
hint.Font = Enum.Font.GothamBold
hint.TextSize = 15
hint.TextColor3 = Color3.new(1, 1, 1)
hint.Visible = false
hint.Parent = gui
do
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = hint
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 12)
	pad.Parent = hint
end

local function operatingId(): string?
	local id = player:GetAttribute("Operating")
	return if type(id) == "string" and id ~= "" then id else nil
end

local function rootPart(): BasePart?
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function headOf(model: Instance): BasePart?
	local head = model:FindFirstChild("Head")
	return if head and head:IsA("Model") then head.PrimaryPart else nil
end

-- The nearest gun close enough to take, if any
local function nearby(): (Model?, any)
	local root = rootPart()
	if not root then
		return nil, nil
	end
	local best: Model? = nil
	local bestType: any = nil
	local bestDist = D.ManReach
	for _, model in CollectionService:GetTagged("Turret") do
		local tt = Config.GetTurret(model:GetAttribute("TurretType"))
		local head = headOf(model)
		if tt and head and tt.Damage > 0 and model:GetAttribute("Powered") == true and model:GetAttribute("Disabled") ~= true then
			local d = (head.Position - root.Position) * Vector3.new(1, 0, 1)
			if d.Magnitude <= bestDist then
				best, bestType, bestDist = model, tt, d.Magnitude
			end
		end
	end
	return best, bestType
end

local function operated(): (Model?, any)
	local id = operatingId()
	if not id then
		return nil, nil
	end
	for _, model in CollectionService:GetTagged("Turret") do
		if model:GetAttribute("Slot") == id and headOf(model) then
			local root = rootPart()
			local head = headOf(model) :: BasePart
			-- ids repeat across layers: ours is the one we are standing at
			if root and (head.Position - root.Position).Magnitude < D.ManLeash + 10 then
				return model, Config.GetTurret(model:GetAttribute("TurretType"))
			end
		end
	end
	return nil, nil
end

local busy = false
local function toggle()
	if busy then
		return
	end
	busy = true
	if operatingId() then
		pcall(function()
			actionRemote:InvokeServer("LeaveTurret", "", "")
		end)
	else
		local model = nearby()
		if model then
			pcall(function()
				actionRemote:InvokeServer("ManTurret", model:GetAttribute("Slot"), "")
			end)
		end
	end
	busy = false
end

UserInputService.InputBegan:Connect(function(input, processed)
	if not processed and input.KeyCode == Enum.KeyCode.E then
		task.spawn(toggle)
	end
end)

-- Where on the screen the player is pointing, and whether they are holding fire
local touchAt: Vector2? = nil
UserInputService.TouchStarted:Connect(function(touch, processed)
	if not processed then
		touchAt = Vector2.new(touch.Position.X, touch.Position.Y)
	end
end)
UserInputService.TouchMoved:Connect(function(touch, processed)
	if touchAt and not processed then
		touchAt = Vector2.new(touch.Position.X, touch.Position.Y)
	end
end)
UserInputService.TouchEnded:Connect(function()
	touchAt = nil
end)

local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Exclude

local lastSent = 0
RunService.Heartbeat:Connect(function()
	local model, tt = operated()
	if not model then
		local near, nearType = nearby()
		hint.Visible = near ~= nil and operatingId() == nil
		if near then
			hint.Text = `E  ·  take the controls of the {nearType.Name}`
		end
		return
	end
	hint.Visible = true
	hint.Text = `{string.upper(tt.Name)}  ·  hold click to fire  ·  E to let go`

	local now = os.clock()
	if now - lastSent < 0.08 then
		return
	end
	lastSent = now
	local camera = Workspace.CurrentCamera
	local root = rootPart()
	if not camera or not root then
		return
	end
	local trigger: boolean
	local ray: Ray
	if touchAt then
		trigger = true
		ray = camera:ScreenPointToRay(touchAt.X, touchAt.Y)
	else
		trigger = UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
		local mouse = UserInputService:GetMouseLocation()
		ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	end
	local ignore: { Instance } = { player.Character :: Instance, model }
	for _, name in { "TileGrid", "Fx" } do
		local inst = Workspace:FindFirstChild(name)
		if inst then
			table.insert(ignore, inst)
		end
	end
	params.FilterDescendantsInstances = ignore
	local result = Workspace:Raycast(ray.Origin, ray.Direction * 1500, params)
	local point: Vector3
	if result then
		point = result.Position
	else
		-- nothing under the pointer: where the ray meets the floor, or far along it
		local floorY = root.Position.Y - 3
		local t = if ray.Direction.Y < -0.01 then (floorY - ray.Origin.Y) / ray.Direction.Y else 600
		point = ray.Origin + ray.Direction * math.clamp(t, 0, 1500)
	end
	aimRemote:FireServer(point, trigger)
end)
