--!strict
-- HUD, build toolbar, hover highlight, click-to-build, the gun, the raid
-- warning panel and the armory.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Format = require(Shared:WaitForChild("Format")) :: any
local remotes = ReplicatedStorage:WaitForChild("Remotes")
local actionRemote = remotes:WaitForChild("Action") :: RemoteFunction
local fireRemote = remotes:WaitForChild("Fire") :: RemoteEvent
local notifyRemote = remotes:WaitForChild("Notify") :: RemoteEvent
local Fx = require(script.Parent:WaitForChild("Fx")) :: any

local GUN_TOOL = "Blaster"

-- Our toolbar handles the gun; hide Roblox's default hotbar
task.spawn(function()
	for _ = 1, 10 do
		if pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.Backpack, false) then
			break
		end
		task.wait(0.5)
	end
end)

local function currentWeapon(): any
	local tier = (player:GetAttribute("WeaponTier") :: number?) or 1
	return Config.Weapons[tier] or Config.Weapons[1]
end

-- ── Tools ────────────────────────────────────────────────────────────────

type Tool = {
	Id: string,
	Title: string,
	Action: string,
	Target: string, -- "Pad", "Rack", "Turret", "Floor" or "None"
	Extra: string?,
	Key: string?, -- letter hotkey (defense bar); build bar uses number keys
	Bar: string?, -- "Defense" puts it in the upper bar
	Cost: number?, -- nil = read live from the RackCost attribute
	Color: Color3,
	Hint: string,
	Button: TextButton?,
	CostLabel: TextLabel?,
}

local tools: { Tool } = {
	{
		Id = "Gun",
		Title = "Pistol",
		Action = "Fire",
		Target = "None",
		Cost = 0,
		Color = Color3.fromRGB(255, 90, 90),
		Hint = "Click (or hold) to shoot gnomes",
	},
	{
		Id = "Rack",
		Title = "Server Rack",
		Action = "PlaceRack",
		Target = "Pad",
		Color = Color3.fromRGB(80, 170, 255),
		Hint = "Click a glowing pad to place a rack",
	},
	{
		Id = "Cable",
		Title = "Network Cable",
		Action = "LayCable",
		Target = "Rack",
		Cost = Config.CableCost,
		Color = Color3.fromRGB(40, 110, 230),
		Hint = "Click an offline rack to wire it to the network core",
	},
}
for _, gpu in Config.Gpus do
	table.insert(tools, {
		Id = gpu.Id,
		Title = gpu.Name,
		Action = "InstallGpu",
		Target = "Rack",
		Extra = gpu.Id,
		Cost = gpu.Cost,
		Color = gpu.Color,
		Hint = `Click a rack to install a {gpu.Name}. Full racks swap out their weakest card.`,
	})
end
local buildToolCount = #tools

for _, turret in Config.TurretTypes do
	table.insert(tools, {
		Id = turret.Id,
		Title = turret.Name,
		Action = "PlaceTurret",
		Target = "Floor",
		Extra = turret.Id,
		Cost = turret.Cost,
		Color = turret.Color,
		Key = turret.Key,
		Bar = "Defense",
		Hint = `{turret.Name}: {turret.Hint} Click the floor to place.`,
	})
end
table.insert(tools, {
	Id = "Upgrade",
	Title = "Upgrade",
	Action = "UpgradeTurret",
	Target = "Turret",
	Cost = 0,
	Color = Color3.fromRGB(110, 255, 140),
	Key = "G",
	Bar = "Defense",
	Hint = "Click a turret to upgrade it (max Lv 3)",
})
table.insert(tools, {
	Id = "Sell",
	Title = "Sell",
	Action = "SellTurret",
	Target = "Turret",
	Cost = 0,
	Color = Color3.fromRGB(255, 110, 110),
	Key = "B",
	Bar = "Defense",
	Hint = "Click a turret to sell it for half its value",
})

local function toolCost(tool: Tool): number
	return tool.Cost or (player:GetAttribute("RackCost") :: number?) or 0
end

-- ── UI ───────────────────────────────────────────────────────────────────

local function make(className: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(className)
	local parent = props.Parent
	for key, value in props do
		if key ~= "Parent" then
			(inst :: any)[key] = value
		end
	end
	if children then
		for _, child in children do
			child.Parent = inst
		end
	end
	inst.Parent = parent
	return inst
end

local function corner(px: number): UICorner
	return make("UICorner", { CornerRadius = UDim.new(0, px) })
end

local gui = make("ScreenGui", {
	Name = "TycoonGui",
	ResetOnSpawn = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = player:WaitForChild("PlayerGui"),
})

-- Cash display
local cashPanel = make("Frame", {
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 8),
	Size = UDim2.fromOffset(260, 74),
	BackgroundColor3 = Color3.fromRGB(20, 22, 28),
	BackgroundTransparency = 0.15,
	Parent = gui,
}, { corner(12) })
local cashLabel = make("TextLabel", {
	Size = UDim2.new(1, -16, 0, 44),
	Position = UDim2.fromOffset(8, 4),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextScaled = true,
	TextColor3 = Color3.new(1, 1, 1),
	Text = "$0",
	Parent = cashPanel,
})
local incomeLabel = make("TextLabel", {
	Size = UDim2.new(1, -16, 0, 22),
	Position = UDim2.fromOffset(8, 48),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextScaled = true,
	TextColor3 = Color3.fromRGB(80, 230, 120),
	Text = "+$0/s",
	Parent = cashPanel,
})

-- Toolbar
local toolbar = make("Frame", {
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -10),
	Size = UDim2.fromOffset(buildToolCount * 128 + 8, 84),
	BackgroundColor3 = Color3.fromRGB(20, 22, 28),
	BackgroundTransparency = 0.15,
	Parent = gui,
}, {
	corner(12),
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

-- Defense bar, above the build bar
local defenseBar = make("Frame", {
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -100),
	Size = UDim2.fromOffset((#tools - buildToolCount) * 112 + 8, 66),
	BackgroundColor3 = Color3.fromRGB(28, 20, 20),
	BackgroundTransparency = 0.15,
	Parent = gui,
}, {
	corner(12),
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}),
})

local hintLabel = make("TextLabel", {
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -174),
	Size = UDim2.fromOffset(600, 24),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamMedium,
	TextSize = 18,
	TextColor3 = Color3.new(1, 1, 1),
	TextStrokeTransparency = 0.4,
	Text = "",
	Parent = gui,
})

local toastLabel = make("TextLabel", {
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 92),
	Size = UDim2.fromOffset(500, 30),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 22,
	TextStrokeTransparency = 0.3,
	TextTransparency = 1,
	TextStrokeColor3 = Color3.new(0, 0, 0),
	Text = "",
	Parent = gui,
})

local toastTween: Tween? = nil
local function toast(message: string?, ok: boolean)
	if not message then
		return
	end
	if toastTween then
		toastTween:Cancel()
	end
	toastLabel.Text = message
	toastLabel.TextColor3 = if ok then Color3.fromRGB(110, 255, 140) else Color3.fromRGB(255, 110, 110)
	toastLabel.TextTransparency = 0
	toastLabel.TextStrokeTransparency = 0.3
	local tween = TweenService:Create(
		toastLabel,
		TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 1.8),
		{ TextTransparency = 1, TextStrokeTransparency = 1 }
	)
	toastTween = tween
	tween:Play()
end

-- ── Tool selection ───────────────────────────────────────────────────────

local currentTool: Tool? = nil

local function updateButtons()
	local cash = (player:GetAttribute("Cash") :: number?) or 0
	for _, tool in tools do
		local button = tool.Button :: TextButton
		local costLabel = tool.CostLabel :: TextLabel
		local cost = toolCost(tool)
		if tool.Id == "Gun" then
			costLabel.Text = currentWeapon().Name
			costLabel.TextColor3 = currentWeapon().Color
		elseif tool.Id == "Upgrade" or tool.Id == "Sell" then
			costLabel.Text = if tool.Id == "Upgrade" then "Lv up" else "50% back"
			costLabel.TextColor3 = Color3.fromRGB(200, 200, 210)
		else
			costLabel.Text = Format.Money(cost)
			costLabel.TextColor3 = if cash >= cost then Color3.fromRGB(110, 255, 140) else Color3.fromRGB(255, 110, 110)
		end
		local stroke = button:FindFirstChildOfClass("UIStroke") :: UIStroke
		stroke.Enabled = currentTool == tool
		button.BackgroundColor3 = if currentTool == tool then Color3.fromRGB(55, 60, 75) else Color3.fromRGB(38, 41, 50)
	end
end

local function selectTool(tool: Tool?)
	if tool and currentTool == tool then
		tool = nil -- clicking the active tool toggles it off
	end
	currentTool = tool
	hintLabel.Text = if tool then `{tool.Hint}   (Q to cancel)` else ""
	UserInputService.MouseIcon = if tool and tool.Id == "Gun" then "rbxasset://textures/GunCursor.png" else ""
	updateButtons()
end

for i, tool in tools do
	local defense = tool.Bar == "Defense"
	local button = make("TextButton", {
		LayoutOrder = i,
		Size = if defense then UDim2.fromOffset(104, 52) else UDim2.fromOffset(120, 68),
		BackgroundColor3 = Color3.fromRGB(38, 41, 50),
		AutoButtonColor = true,
		Text = "",
		Parent = if defense then defenseBar else toolbar,
	}, {
		corner(10),
		make("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 2, Enabled = false }),
		make("Frame", {
			Size = UDim2.new(1, -16, 0, 4),
			Position = UDim2.fromOffset(8, 6),
			BackgroundColor3 = tool.Color,
			BorderSizePixel = 0,
		}, { corner(2) }),
		make("TextLabel", {
			Size = UDim2.new(1, -8, 0, if defense then 16 else 22),
			Position = UDim2.fromOffset(4, if defense then 12 else 14),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextScaled = true,
			TextColor3 = Color3.new(1, 1, 1),
			Text = if tool.Id == "Gun" then "Gun" else tool.Title,
		}),
		make("TextLabel", {
			Position = UDim2.new(1, -4, 0, 2),
			AnchorPoint = Vector2.new(1, 0),
			Size = UDim2.fromOffset(16, 14),
			BackgroundTransparency = 1,
			Font = Enum.Font.Gotham,
			TextSize = 11,
			TextColor3 = Color3.fromRGB(150, 150, 160),
			Text = tool.Key or tostring(i),
		}),
	})
	tool.CostLabel = make("TextLabel", {
		Size = UDim2.new(1, -8, 0, if defense then 18 else 22),
		Position = UDim2.fromOffset(4, if defense then 30 else 40),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		Text = "",
		Parent = button,
	})
	tool.Button = button
	button.Activated:Connect(function()
		selectTool(tool)
	end)
end

local function updateCash()
	local cash = (player:GetAttribute("Cash") :: number?) or 0
	local income = (player:GetAttribute("Income") :: number?) or 0
	cashLabel.Text = Format.Money(cash)
	incomeLabel.Text = `+{Format.Money(income)}/s`
	updateButtons()
end
player:GetAttributeChangedSignal("Cash"):Connect(updateCash)
player:GetAttributeChangedSignal("Income"):Connect(updateCash)
player:GetAttributeChangedSignal("RackCost"):Connect(updateButtons)
updateCash()

-- ── Targeting ────────────────────────────────────────────────────────────

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

local function isValidTarget(inst: Instance, tool: Tool): boolean
	if inst:GetAttribute("Kind") ~= tool.Target or inst:GetAttribute("Owner") ~= player.UserId then
		return false
	end
	if tool.Action == "LayCable" and inst:GetAttribute("Cabled") then
		return false
	end
	return true
end

local function findTarget(ray: Ray): Instance?
	local tool = currentTool
	if not tool or tool.Target == "Floor" or tool.Target == "None" then
		return nil
	end
	rayParams.FilterDescendantsInstances = { player.Character :: any }
	local result = Workspace:Raycast(ray.Origin, ray.Direction * 600, rayParams)
	if not result then
		return nil
	end
	local inst: Instance? = result.Instance
	while inst and inst ~= Workspace do
		if inst:GetAttribute("Kind") then
			return if isValidTarget(inst, tool) then inst else nil
		end
		inst = inst.Parent
	end
	return nil
end

local hovered: Instance? = nil
local highlight: Highlight? = nil

local function setHover(target: Instance?)
	if target == hovered and (target == nil or highlight ~= nil and highlight.Parent ~= nil) then
		return
	end
	hovered = target
	if highlight then
		highlight:Destroy()
		highlight = nil
	end
	if target then
		local h = Instance.new("Highlight")
		h.FillColor = if currentTool then currentTool.Color else Color3.new(1, 1, 1)
		h.FillTransparency = 0.6
		h.OutlineColor = Color3.new(1, 1, 1)
		h.Parent = target
		highlight = h
	end
end

RunService.RenderStepped:Connect(function()
	if not currentTool or not UserInputService.MouseEnabled then
		setHover(nil)
		return
	end
	local camera = Workspace.CurrentCamera
	local mouse = UserInputService:GetMouseLocation()
	setHover(findTarget(camera:ViewportPointToRay(mouse.X, mouse.Y)))
end)

-- ── Gun ──────────────────────────────────────────────────────────────────

local function gunSelected(): boolean
	return currentTool ~= nil and currentTool.Id == "Gun"
end

-- Keep the held gun in sync with the toolbar (also covers respawns and upgrades)
task.spawn(function()
	while true do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local backpack = player:FindFirstChildOfClass("Backpack")
		if humanoid and humanoid.Health > 0 and character then
			local held = character:FindFirstChild(GUN_TOOL)
			if gunSelected() and not held and backpack then
				local tool = backpack:FindFirstChild(GUN_TOOL)
				if tool and tool:IsA("Tool") then
					humanoid:EquipTool(tool)
				end
			elseif not gunSelected() and held then
				humanoid:UnequipTools()
			end
		end
		task.wait(0.2)
	end
end)

local shotParams = RaycastParams.new()
shotParams.FilterType = Enum.RaycastFilterType.Exclude
local nextShot = 0
local firing = false

local function shoot(ray: Ray)
	local character = player.Character
	local tool = character and character:FindFirstChild(GUN_TOOL)
	local handle = tool and tool:FindFirstChild("Handle")
	local muzzle = handle and handle:FindFirstChild("Muzzle") :: Attachment?
	if not character or not muzzle then
		return
	end
	local weapon = currentWeapon()
	local now = os.clock()
	if now < nextShot then
		return
	end
	nextShot = now + 1 / weapon.FireRate

	local ignore: { Instance } = { character, Fx.Folder() }
	local grid = Workspace:FindFirstChild("TileGrid")
	if grid then
		table.insert(ignore, grid)
	end
	shotParams.FilterDescendantsInstances = ignore
	local result = Workspace:Raycast(ray.Origin, ray.Direction * 1000, shotParams)
	local from = muzzle.WorldPosition
	local aim = if result then result.Position else ray.Origin + ray.Direction * weapon.Range
	if (aim - from).Magnitude > weapon.Range then
		aim = from + (aim - from).Unit * weapon.Range
	end

	local gnome: Instance? = nil
	local inst: Instance? = if result then result.Instance else nil
	while inst and inst ~= Workspace do
		if inst:GetAttribute("Gnome") then
			gnome = inst
			break
		end
		inst = inst.Parent
	end

	Fx.Tracer(from, aim, weapon.Color, if weapon.Splash > 0 then 0.35 else 0.12)
	if weapon.Splash > 0 and result then
		Fx.Boom(aim, weapon.Splash, weapon.Color)
	end
	fireRemote:FireServer(aim, gnome)
end

RunService.Heartbeat:Connect(function()
	if firing and gunSelected() and UserInputService.MouseEnabled then
		local mouse = UserInputService:GetMouseLocation()
		shoot(Workspace.CurrentCamera:ViewportPointToRay(mouse.X, mouse.Y))
	end
end)

-- ── Turret placement ─────────────────────────────────────────────────────

local ghost: Model? = nil
local ghostPad: Part? = nil
local ghostRing: Part? = nil
local ghostSpot: Vector3? = nil -- plot-local snapped spot, nil when blocked
local ghostReason: string? = nil
local floorParams = RaycastParams.new()
floorParams.FilterType = Enum.RaycastFilterType.Exclude

local function clearGhost()
	if ghost then
		ghost:Destroy()
		ghost = nil
	end
	ghostSpot = nil
end

local function ghostPart(size: Vector3, transparency: number, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Size = size
	p.Transparency = transparency
	if shape then
		p.Shape = shape
	end
	p.Parent = ghost
	return p
end

local function turretOverlap(lx: number, lz: number, footprint: number): boolean
	for _, m in CollectionService:GetTagged("Turret") do
		if m:GetAttribute("Owner") == player.UserId then
			local other = Config.GetTurret(m:GetAttribute("TurretType"))
			local ox, oz = m:GetAttribute("X") :: number?, m:GetAttribute("Z") :: number?
			if other and ox and oz then
				local half = (footprint + other.Footprint) / 2
				if math.abs(ox - lx) < half and math.abs(oz - lz) < half then
					return true
				end
			end
		end
	end
	return false
end

local function updateGhost(ray: Ray)
	local tool = currentTool
	local tt = if tool and tool.Target == "Floor" then Config.GetTurret(tool.Extra) else nil
	local origin = player:GetAttribute("PlotOrigin") :: Vector3?
	if not tool or not tt or not origin then
		clearGhost()
		return
	end
	if not ghost or ghost:GetAttribute("Type") ~= tt.Id then
		clearGhost()
		local model = Instance.new("Model")
		model.Name = "TurretGhost"
		model:SetAttribute("Type", tt.Id)
		ghost = model
		ghostPad = ghostPart(Vector3.new(tt.Footprint, 0.25, tt.Footprint), 0.35)
		ghostRing = ghostPart(Vector3.new(0.06, tt.Range * 2, tt.Range * 2), 0.85, Enum.PartType.Cylinder)
		model.Parent = Workspace
	end

	local ignore: { Instance } = { ghost :: Model, Fx.Folder() }
	if player.Character then
		table.insert(ignore, player.Character)
	end
	local grid = Workspace:FindFirstChild("TileGrid")
	if grid then
		table.insert(ignore, grid)
	end
	floorParams.FilterDescendantsInstances = ignore
	local result = Workspace:Raycast(ray.Origin, ray.Direction * 500, floorParams)
	if not result then
		ghostSpot = nil
		return
	end
	local step = Config.Defense.Grid
	local lx = math.floor((result.Position.X - origin.X) / step + 0.5) * step
	local lz = math.floor((result.Position.Z - origin.Z) / step + 0.5) * step
	local reason = Config.TurretBlocked(lx, lz, tt.Footprint, (player:GetAttribute("PadCount") :: number?) or Config.Warehouse.Columns)
	if not reason and turretOverlap(lx, lz, tt.Footprint) then
		reason = "Too close to another turret"
	end
	if not reason and ((player:GetAttribute("TurretCount") :: number?) or 0) >= Config.Defense.MaxTurrets then
		reason = "Turret limit reached"
	end
	local world = origin + Vector3.new(lx, 1, lz)
	local color = if reason then Color3.fromRGB(255, 70, 70) else Color3.fromRGB(80, 255, 120)
	local pad, ring = ghostPad :: Part, ghostRing :: Part
	pad.CFrame = CFrame.new(world + Vector3.new(0, 0.15, 0))
	pad.Color = color
	ring.CFrame = CFrame.new(world + Vector3.new(0, 0.08, 0)) * CFrame.Angles(0, 0, math.rad(90))
	ring.Color = color
	ghostSpot = if reason then nil else Vector3.new(lx, 0, lz)
	ghostReason = reason
	hintLabel.Text = if reason then `{tt.Name}: {reason}` else `{tool.Hint}   (Q to cancel)`
end

local placing = false
local function placeTurretAt(ray: Ray)
	local tool = currentTool
	if not tool or placing then
		return
	end
	updateGhost(ray)
	local spot = ghostSpot
	if not spot then
		toast(ghostReason or "Can't build there", false)
		return
	end
	placing = true
	local ok, success, message = pcall(function()
		return actionRemote:InvokeServer("PlaceTurret", tool.Extra, spot)
	end)
	placing = false
	if ok then
		toast(message, success)
	else
		toast("Connection hiccup, try again", false)
	end
end

local function sellValue(tt: any, level: number): number
	local value = tt.Cost
	for l = 1, level - 1 do
		value += Config.UpgradeCost(tt, l) or 0
	end
	return math.floor(value * Config.Defense.SellRefund)
end

RunService.RenderStepped:Connect(function()
	local tool = currentTool
	if tool and tool.Target == "Floor" and UserInputService.MouseEnabled then
		local mouse = UserInputService:GetMouseLocation()
		updateGhost(Workspace.CurrentCamera:ViewportPointToRay(mouse.X, mouse.Y))
	elseif ghost then
		clearGhost()
	end
	-- Show what the hovered turret costs to upgrade / pays when sold
	if tool and tool.Target == "Turret" then
		local target = hovered
		local tt = target and Config.GetTurret(target:GetAttribute("TurretType"))
		if target and tt then
			local level = (target:GetAttribute("Level") :: number?) or 1
			if tool.Id == "Upgrade" then
				local cost = Config.UpgradeCost(tt, level)
				hintLabel.Text = if cost then `Upgrade {tt.Name} to Lv {level + 1}: {Format.Money(cost)}` else `{tt.Name} is max level`
			else
				hintLabel.Text = `Sell {tt.Name} (Lv {level}) for {Format.Money(sellValue(tt, level))}`
			end
		else
			hintLabel.Text = `{tool.Hint}   (Q to cancel)`
		end
	end
end)

local busy = false
local function tryBuildAt(screenPos: Vector3)
	local tool = currentTool
	if not tool or busy then
		return
	end
	if tool.Id == "Gun" then
		shoot(Workspace.CurrentCamera:ScreenPointToRay(screenPos.X, screenPos.Y))
		return
	end
	if tool.Target == "Floor" then
		placeTurretAt(Workspace.CurrentCamera:ScreenPointToRay(screenPos.X, screenPos.Y))
		return
	end
	local camera = Workspace.CurrentCamera
	local target = findTarget(camera:ScreenPointToRay(screenPos.X, screenPos.Y))
	if not target then
		return
	end
	busy = true
	local ok, success, message = pcall(function()
		return actionRemote:InvokeServer(tool.Action, target:GetAttribute("Slot"), tool.Extra)
	end)
	busy = false
	if ok then
		toast(message, success)
	else
		toast("Connection hiccup, try again", false)
	end
end

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.Q or input.KeyCode == Enum.KeyCode.Escape then
		selectTool(nil)
		return
	end
	local number = input.KeyCode.Value - Enum.KeyCode.One.Value + 1
	if input.UserInputType == Enum.UserInputType.Keyboard and number >= 1 and number <= buildToolCount then
		selectTool(tools[number])
		return
	end
	if input.UserInputType == Enum.UserInputType.Keyboard then
		for _, tool in tools do
			if tool.Key and input.KeyCode.Name == tool.Key then
				selectTool(tool)
				return
			end
		end
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 and gunSelected() then
		firing = true
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		tryBuildAt(input.Position)
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		firing = false
	end
end)

-- ── Raid panel ───────────────────────────────────────────────────────────

local raidPanel = make("Frame", {
	Position = UDim2.fromOffset(12, 64),
	Size = UDim2.fromOffset(240, 66),
	BackgroundColor3 = Color3.fromRGB(20, 22, 28),
	BackgroundTransparency = 0.15,
	Parent = gui,
}, { corner(12) })
local threatLabel = make("TextLabel", {
	Size = UDim2.new(1, -20, 0, 24),
	Position = UDim2.fromOffset(10, 6),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextScaled = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Color3.fromRGB(255, 200, 60),
	Text = "",
	Parent = raidPanel,
})
local raidLabel = make("TextLabel", {
	Size = UDim2.new(1, -20, 0, 22),
	Position = UDim2.fromOffset(10, 36),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextScaled = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Color3.new(1, 1, 1),
	Text = "",
	Parent = raidPanel,
})

local alertLabel = make("TextLabel", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.28),
	Size = UDim2.fromOffset(800, 44),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextScaled = true,
	TextColor3 = Color3.fromRGB(255, 70, 70),
	TextStrokeTransparency = 0.2,
	TextTransparency = 1,
	TextStrokeColor3 = Color3.new(0, 0, 0),
	Text = "",
	Parent = gui,
})

local alertTween: Tween? = nil
local function alert(message: string)
	if alertTween then
		alertTween:Cancel()
	end
	alertLabel.Text = message
	alertLabel.TextTransparency = 0
	alertLabel.TextStrokeTransparency = 0.2
	local tween = TweenService:Create(
		alertLabel,
		TweenInfo.new(0.8, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 3),
		{ TextTransparency = 1, TextStrokeTransparency = 1 }
	)
	alertTween = tween
	tween:Play()
end

notifyRemote.OnClientEvent:Connect(function(message: string, kind: string)
	if kind == "alert" then
		alert(message)
	else
		toast(message, kind == "good")
	end
end)

local lastRaidState = ""
task.spawn(function()
	while true do
		local state = (player:GetAttribute("RaidState") :: string?) or "Calm"
		local threat = (player:GetAttribute("Threat") :: number?) or 0
		local compute = (player:GetAttribute("Compute") :: number?) or 0
		threatLabel.Text = `GNOME THREAT LV {threat}`
		if state == "Active" then
			local left = (player:GetAttribute("GnomesLeft") :: number?) or 0
			raidLabel.Text = `RAID! {left} gnome{if left == 1 then "" else "s"} left`
			raidLabel.TextColor3 = Color3.fromRGB(255, 80, 80)
		elseif compute <= 0 then
			raidLabel.Text = "No GPUs, no gnomes."
			raidLabel.TextColor3 = Color3.fromRGB(170, 170, 180)
		else
			local at = (player:GetAttribute("RaidAt") :: number?) or 0
			local remaining = math.max(math.ceil(at - Workspace:GetServerTimeNow()), 0)
			local text = string.format("%d:%02d", remaining // 60, remaining % 60)
			if state == "Incoming" then
				raidLabel.Text = `INCOMING IN {text}`
				raidLabel.TextColor3 = if os.clock() % 0.6 < 0.3 then Color3.fromRGB(255, 80, 80) else Color3.new(1, 1, 1)
			else
				raidLabel.Text = `Next raid in {text}`
				raidLabel.TextColor3 = Color3.new(1, 1, 1)
			end
		end
		-- Grab the gun when a raid kicks off, unless you're mid-build
		if state == "Active" and lastRaidState ~= "Active" and currentTool == nil then
			selectTool(tools[1])
		end
		lastRaidState = state
		task.wait(0.1)
	end
end)

-- ── Armory ───────────────────────────────────────────────────────────────

local armory = make("Frame", {
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -12, 0.5, 0),
	Size = UDim2.fromOffset(230, 196),
	BackgroundColor3 = Color3.fromRGB(20, 22, 28),
	BackgroundTransparency = 0.15,
	Parent = gui,
}, { corner(12) })
make("TextLabel", {
	Size = UDim2.new(1, -20, 0, 24),
	Position = UDim2.fromOffset(10, 8),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextScaled = true,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Color3.new(1, 1, 1),
	Text = "ARMORY",
	Parent = armory,
})

type UpgradeRow = { List: { any }, Attribute: string, Action: string, Stat: (any) -> string, Current: TextLabel, Button: TextButton }
local rows: { UpgradeRow } = {}

local function upgradeRow(y: number, list: { any }, attribute: string, action: string, stat: (any) -> string)
	local current = make("TextLabel", {
		Size = UDim2.new(1, -20, 0, 18),
		Position = UDim2.fromOffset(10, y),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextScaled = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(200, 200, 210),
		Text = "",
		Parent = armory,
	})
	local button = make("TextButton", {
		Size = UDim2.new(1, -20, 0, 44),
		Position = UDim2.fromOffset(10, y + 22),
		BackgroundColor3 = Color3.fromRGB(38, 41, 50),
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextWrapped = true,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "",
		Parent = armory,
	}, { corner(8) })
	local row: UpgradeRow = { List = list, Attribute = attribute, Action = action, Stat = stat, Current = current, Button = button }
	table.insert(rows, row)
	button.Activated:Connect(function()
		if busy then
			return
		end
		busy = true
		local ok, success, message = pcall(function()
			return actionRemote:InvokeServer(action, "")
		end)
		busy = false
		if ok then
			toast(message, success)
		else
			toast("Connection hiccup, try again", false)
		end
	end)
end

upgradeRow(40, Config.Weapons, "WeaponTier", "BuyWeapon", function(w)
	return `{w.Damage} dmg, {w.FireRate}/s{if w.Splash > 0 then ", splash" else ""}`
end)
upgradeRow(116, Config.Armor, "ArmorTier", "BuyArmor", function(a)
	return `{a.MaxHealth} HP`
end)

local function updateArmory()
	local cash = (player:GetAttribute("Cash") :: number?) or 0
	for _, row in rows do
		local tier = (player:GetAttribute(row.Attribute) :: number?) or 1
		local cur = row.List[tier]
		local nxt = row.List[tier + 1]
		row.Current.Text = `{cur.Name}  ·  {row.Stat(cur)}`
		if nxt then
			row.Button.Text = `Upgrade: {nxt.Name} ({row.Stat(nxt)})\n{Format.Money(nxt.Cost)}`
			row.Button.TextColor3 = if cash >= nxt.Cost then Color3.fromRGB(110, 255, 140) else Color3.fromRGB(255, 130, 130)
			row.Button.AutoButtonColor = true
		else
			row.Button.Text = "MAXED OUT"
			row.Button.TextColor3 = Color3.fromRGB(255, 200, 60)
			row.Button.AutoButtonColor = false
		end
	end
end
player:GetAttributeChangedSignal("Cash"):Connect(updateArmory)
player:GetAttributeChangedSignal("WeaponTier"):Connect(function()
	updateArmory()
	updateButtons()
end)
player:GetAttributeChangedSignal("ArmorTier"):Connect(updateArmory)
updateArmory()

updateButtons()
