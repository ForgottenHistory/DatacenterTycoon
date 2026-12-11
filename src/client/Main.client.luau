--!strict
-- HUD, toolbar, hands-on building (click / hold on what you're pointing at),
-- the gun, turret placement and the raid warning panel. Shopping and upgrades
-- happen on the desk computer (see Computer).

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
local holdRemote = remotes:WaitForChild("Hold") :: RemoteEvent
local Fx = require(script.Parent:WaitForChild("Fx")) :: any
local Sfx = require(script.Parent:WaitForChild("Sfx")) :: any
local Computer = require(script.Parent:WaitForChild("Computer")) :: any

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
	return Config.GetWeapon(player:GetAttribute("Weapon")) or Config.Weapons[1]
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
		Id = "Remove",
		Title = "Remove",
		Action = "Remove",
		Target = "None",
		Cost = 0,
		Color = Color3.fromRGB(255, 150, 60),
		Hint = "Hold click on an installed part to pull it out, or click a crate to return it",
	},
}
local buildToolCount = #tools

table.insert(tools, {
	Id = "Upgrade",
	Title = "Upgrade",
	Action = "UpgradeTurret",
	Target = "Turret",
	Cost = 0,
	Color = Color3.fromRGB(110, 255, 140),
	Key = "G",
	Bar = "Defense",
	Hint = "Click a turret to upgrade it (max Lv 3). New turrets are ordered at the computer.",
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
	Position = UDim2.new(0.5, 0, 0, 124),
	Size = UDim2.fromOffset(700, 30),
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
		elseif tool.Id == "Remove" then
			costLabel.Text = "Pull parts"
			costLabel.TextColor3 = Color3.fromRGB(200, 200, 210)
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
	local netFull = ((player:GetAttribute("NetLoad") :: number?) or 0) > ((player:GetAttribute("NetCapacity") :: number?) or 0)
	local powerShort = ((player:GetAttribute("PowerDraw") :: number?) or 0) > ((player:GetAttribute("PowerSupply") :: number?) or 0)
	local throttled = netFull or powerShort
	incomeLabel.Text = `+{Format.Money(income)}/s` .. (if powerShort then "  (low power)" elseif netFull then "  (network full)" else "")
	incomeLabel.TextColor3 = if throttled then Color3.fromRGB(255, 170, 40) else Color3.fromRGB(80, 230, 120)
	updateButtons()
end
player:GetAttributeChangedSignal("Cash"):Connect(updateCash)
player:GetAttributeChangedSignal("Income"):Connect(updateCash)
player:GetAttributeChangedSignal("NetLoad"):Connect(updateCash)
player:GetAttributeChangedSignal("PowerDraw"):Connect(updateCash)
player:GetAttributeChangedSignal("PowerSupply"):Connect(updateCash)
player:GetAttributeChangedSignal("NetCapacity"):Connect(updateCash)
player:GetAttributeChangedSignal("Weapon"):Connect(updateCash)

-- A ping when something you built starts earning
local lastIncome = (player:GetAttribute("Income") :: number?) or 0
player:GetAttributeChangedSignal("Income"):Connect(function()
	local income = (player:GetAttribute("Income") :: number?) or 0
	if income > lastIncome then
		Sfx.Play("Online")
	end
	lastIncome = income
end)
updateCash()

-- ── Targeting ────────────────────────────────────────────────────────────

-- Whose layer I'm standing on: its things are mine to work on (co-op)
local function floorOwner(): number
	return (player:GetAttribute("FloorOwner") :: number?) or player.UserId
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

local function isValidTarget(inst: Instance, tool: Tool): boolean
	if inst:GetAttribute("Kind") ~= tool.Target or inst:GetAttribute("Owner") ~= floorOwner() then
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

local function setHover(target: Instance?, color: Color3?)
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
		h.FillColor = color or (if currentTool then currentTool.Color else Color3.new(1, 1, 1))
		h.FillTransparency = if color then 0.75 else 0.6
		h.DepthMode = Enum.HighlightDepthMode.Occluded
		h.OutlineColor = Color3.new(1, 1, 1)
		h.Parent = target
		highlight = h
	end
end

-- ── Hands-on building ────────────────────────────────────────────────────
-- With no tool out (or the Remove tool), whatever you point at tells you what
-- clicking or holding will do: pick up a crate, slot a part into a bay, hold
-- to push it in, grab a cable end, plug it in...

type Act = {
	Key: string, -- identity, so a hold survives the rack being redrawn
	Text: string,
	Mode: string, -- "click", "hold" or "none"
	Action: string?,
	A: string?,
	B: string?,
	Duration: number?,
}

local GOOD = Color3.fromRGB(110, 255, 140)
local KIND_NAMES = { Psu = "PSU", Switch = "Network Switch", Gpu = "GPU", Rack = "Rack Kit", Turret = "turret", Wheel = "Hamster Wheel Kit", Hamster = "hamster" }

local function handsMode(): boolean
	return currentTool == nil or currentTool.Id == "Remove"
end

local function carried(): { string }
	local list = {}
	for id in string.gmatch((player:GetAttribute("Carry") :: string?) or "", "[^,]+") do
		table.insert(list, id)
	end
	return list
end

-- Mirrors the server: the best (dearest) part of that kind you carry goes in;
-- between equals, the selected one. `except` skips a part id, for swaps.
local function carriedOfKind(kind: string, except: string?): any
	local list = carried()
	local active = (player:GetAttribute("CarryActive") :: number?) or 1
	local best, bestCost = nil, -1
	for i = #list, 1, -1 do
		local part = Config.GetPart(list[i])
		if part and part.Kind == kind and part.Id ~= except then
			if part.Cost > bestCost or (part.Cost == bestCost and i == active) then
				best, bestCost = part, part.Cost
			end
		end
	end
	return best
end

local function info(text: string): Act
	return { Key = "", Text = text, Mode = "none" }
end

-- What it costs to wire up the turret with this id (looked up from its model)
local function turretCableCost(id: string): number
	for _, model in CollectionService:GetTagged("Turret") do
		if model:GetAttribute("Slot") == id and model:GetAttribute("Owner") == floorOwner() then
			local tt = Config.GetTurret(model:GetAttribute("TurretType"))
			local x, z = model:GetAttribute("X") :: number?, model:GetAttribute("Z") :: number?
			if tt and x and z then
				return Config.TurretCableCost(x, z, tt.Footprint)
			end
		end
	end
	return 0
end

local function resolve(inst: Instance): Act
	local kind = inst:GetAttribute("Kind") :: string
	local slot = (inst:GetAttribute("Slot") :: string?) or ""
	local removing = currentTool ~= nil
	local cable = (player:GetAttribute("Cable") :: string?) or ""
	local cableFrom = (player:GetAttribute("CableFrom") :: string?) or ""

	if kind == "Source" then
		local wants = if slot == "Core" then "Net" else "Power"
		local name = if slot == "Core" then "network" else "power"
		if cable == "" then
			return { Key = "Port|" .. slot, Text = `Click to grab a {name} cable`, Mode = "click", Action = "Port", A = slot, B = "" }
		elseif cable ~= wants then
			return info(`That's not a {name} cable`)
		elseif cableFrom == slot .. "|" then
			return { Key = "Port|" .. slot, Text = "Click to put the cable back", Mode = "click", Action = "Port", A = slot, B = "" }
		end
		local rackSlot = tonumber(string.match(cableFrom, "^(%d+)|"))
		local wheelIndex = Config.WheelIndex(string.match(cableFrom, "^(W%d+)|"))
		local turretId = string.match(cableFrom, "^T(%d+)|")
		local cost = if rackSlot
			then Config.CableCost(wants, rackSlot)
			elseif wheelIndex then Config.WheelCableCost(wheelIndex)
			elseif turretId then turretCableCost(turretId)
			else 0
		return { Key = "Port|" .. slot, Text = `Click to connect the {name} cable  ({Format.Money(cost)})`, Mode = "click", Action = "Port", A = slot, B = "" }
	end

	if kind == "Turret" or kind == "TurretPort" then
		-- The junction box, or anywhere on a turret that has no power yet
		local model = if kind == "Turret" then inst else inst.Parent
		local tt = if model then Config.GetTurret(model:GetAttribute("TurretType")) else nil
		if not model or not tt or removing then
			return info("")
		end
		local where = "T" .. slot
		local key = `Port|{where}|Power`
		if model:GetAttribute("Powered") == true then
			if kind == "Turret" and tt.Damage > 0 and model:GetAttribute("Disabled") ~= true and cable == "" then
				if player:GetAttribute("Operating") == slot then
					return info("")
				end
				return { Key = "ManTurret|" .. slot, Text = `Click to take the controls of the {tt.Name}`, Mode = "click", Action = "ManTurret", A = slot, B = "" }
			end
			return info(if kind == "TurretPort" then `{tt.Name} is drawing {Format.Watts(tt.Watts)}` else "")
		elseif cable == "" then
			return { Key = key, Text = `No power. Click to pull a power cable from the {tt.Name} (then click the breaker cabinet)`, Mode = "click", Action = "Port", A = where, B = "Power" }
		elseif cable ~= "Power" then
			return info("Turrets take a power cable")
		elseif cableFrom == `{where}|Power` then
			return { Key = key, Text = "Click to put the cable back", Mode = "click", Action = "Port", A = where, B = "Power" }
		end
		return { Key = key, Text = `Click to power the {tt.Name}  ({Format.Money(turretCableCost(slot))}, draws {Format.Watts(tt.Watts)})`, Mode = "click", Action = "Port", A = where, B = "Power" }
	end

	if kind == "WheelPort" then
		local key = `Port|{slot}|Out`
		if inst:GetAttribute("State") == 2 then
			return info("Wheel connected to the breaker")
		elseif cable == "" then
			return { Key = key, Text = "Click to pull a power cable from here (then click the breaker cabinet)", Mode = "click", Action = "Port", A = slot, B = "Out" }
		elseif cable ~= "Power" then
			return info("The generator takes a power cable")
		elseif cableFrom == `{slot}|Out` then
			return { Key = key, Text = "Click to put the cable back", Mode = "click", Action = "Port", A = slot, B = "Out" }
		end
		local cost = Config.WheelCableCost(Config.WheelIndex(slot) or 1)
		return { Key = key, Text = `Click to plug in the power cable  ({Format.Money(cost)})`, Mode = "click", Action = "Port", A = slot, B = "Out" }
	end

	if kind == "Port" then
		local portId = inst:GetAttribute("Port") :: string
		local wants = inst:GetAttribute("Cable") :: string
		local state = (inst:GetAttribute("State") :: number?) or 0
		local key = `Port|{slot}|{portId}`
		if wants == "Patch" then
			if state == 2 then
				return info("Patched in")
			elseif cable == "" then
				return { Key = key, Text = "Click to start a patch cable here", Mode = "click", Action = "Port", A = slot, B = portId }
			elseif cable ~= "Patch" then
				return info("Wrong cable for this port")
			elseif cableFrom == `{slot}|{portId}` then
				return { Key = key, Text = "Click to put the cable back", Mode = "click", Action = "Port", A = slot, B = portId }
			end
			return { Key = key, Text = `Click to plug in the patch cable  ({Format.Money(Config.Build.PatchCost)})`, Mode = "click", Action = "Port", A = slot, B = portId }
		end
		local name = if wants == "Power" then "power" else "network"
		if state == 2 then
			return info(if wants == "Power" then "Power connected" else "Uplink connected")
		elseif state == 1 then
			return { Key = `Replug|{slot}|{portId}`, Text = `Hold to plug the {name} cable back in`, Mode = "hold", Action = "Replug", A = slot, B = portId, Duration = Config.Build.ReplugTime }
		elseif cable == "" then
			local from = if wants == "Power" then "breaker cabinet" else "network core"
			return { Key = key, Text = `Click to pull a {name} cable from here (then click the {from})`, Mode = "click", Action = "Port", A = slot, B = portId }
		elseif cable ~= wants then
			return info(`This port takes a {name} cable`)
		elseif cableFrom == `{slot}|{portId}` then
			return { Key = key, Text = "Click to put the cable back", Mode = "click", Action = "Port", A = slot, B = portId }
		end
		local cost = Config.CableCost(wants, tonumber(slot) or 1)
		return { Key = key, Text = `Click to plug in the {name} cable  ({Format.Money(cost)})`, Mode = "click", Action = "Port", A = slot, B = portId }
	end

	if cable ~= "" then
		return info("You're holding a cable. Click a matching port, or press Q to drop it.")
	end

	if kind == "Computer" then
		return { Key = "Computer", Text = "Click to use the computer  (parts, upgrades, turrets)", Mode = "click", Action = "OpenComputer", A = "", B = "" }
	end

	if kind == "Matrix" then
		local level = (player:GetAttribute("MatrixLevel") :: number?) or 0
		local nextLevel = Config.MatrixLevels[level + 1]
		if not nextLevel then
			return info("The Matrix. It wants nothing more. For now.")
		end
		local paid = (player:GetAttribute("MatrixPaid") :: number?) or 0
		return {
			Key = "Feed|Matrix|",
			Text = `Hold to feed the Matrix  ({Format.Money(paid)} / {Format.Money(nextLevel.Cost)})  ·  unlocks {Config.MatrixUnlocks(nextLevel.Level)}`,
			Mode = "hold", Action = "Feed", A = "Matrix", B = "", Duration = Config.MatrixFeedTime,
		}
	end

	if kind == "WheelPad" then
		if carriedOfKind("Wheel") then
			return { Key = "PlaceWheel|" .. slot, Text = "Click to set the Hamster Wheel Kit down here", Mode = "click", Action = "PlaceWheel", A = slot, B = "" }
		end
		return info("Hamster wheel spot. Order a wheel kit at the computer (Hamster Mart) and carry it here.")
	elseif kind == "Wheel" then
		if inst:GetAttribute("Built") == false then
			local step = ((inst:GetAttribute("Progress") :: number?) or 0) + 1
			return { Key = "AssembleWheel|" .. slot .. "|", Text = `Hold to assemble the wheel  (step {step}/{Config.Power.AssembleSteps})`, Mode = "hold", Action = "AssembleWheel", A = slot, B = "", Duration = Config.Build.AssembleStepTime }
		end
		local running = Config.GetHamster(inst:GetAttribute("Hamster"))
		local have = carriedOfKind("Hamster")
		if removing then
			if running then
				return { Key = "TakeHamster|" .. slot, Text = `Click to take the {running.Name} out`, Mode = "click", Action = "TakeHamster", A = slot, B = "" }
			end
			return info("No hamster in this wheel")
		elseif have and (not running or running.Id ~= have.Id) then
			local text = if running then `Click to swap in the {have.Name}  (the {running.Name} comes out)` else `Click to put the {have.Name} in the wheel`
			return { Key = "PutHamster|" .. slot, Text = text, Mode = "click", Action = "PutHamster", A = slot, B = "" }
		elseif not running then
			return info("Empty wheel. Order a hamster at the computer (Hamster Mart) and carry it here.")
		end
		return info(`{running.Name}  ·  {Format.Watts(running.Watts)}` .. (if inst:GetAttribute("Cable") == 2 then "" else "  ·  not connected to the breaker"))
	end

	if kind == "Crate" then
		local part = Config.GetPart(inst:GetAttribute("PartId"))
		local name = if part then part.Name else "crate"
		if removing then
			return { Key = "SellCrate|" .. slot, Text = `Click to send the {name} back for a 50% refund`, Mode = "click", Action = "SellCrate", A = slot, B = "" }
		end
		if part and (part.Kind == "Weapon" or part.Kind == "Robot") then
			return { Key = "PickUp|" .. slot, Text = `Click to unpack the {name}`, Mode = "click", Action = "PickUp", A = slot, B = "" }
		end
		local slots = (player:GetAttribute("CarrySlots") :: number?) or 1
		if #carried() >= slots then
			return info(`Hands full ({slots}/{slots}). Install what you're carrying, or upgrade your pack.`)
		end
		return { Key = "PickUp|" .. slot, Text = `Click to pick up the {name}`, Mode = "click", Action = "PickUp", A = slot, B = "" }
	elseif kind == "Trash" then
		local list = carried()
		if #list > 0 then
			local active = math.clamp((player:GetAttribute("CarryActive") :: number?) or 1, 1, #list)
			local part = Config.GetPart(list[active])
			local name = if part then part.Name else "part"
			return { Key = "Trash", Text = `Click to throw the {name} away  ({math.floor(Config.Trash.Refund * 100)}% back)`, Mode = "click", Action = "Trash", A = "", B = "" }
		end
		return info(`Trash can. Carry a part you don't want here to bin it for {math.floor(Config.Trash.Refund * 100)}% of its price.`)
	elseif kind == "Depot" then
		if #carried() > 0 then
			return { Key = "Drop", Text = "Click to put what you're carrying back on the pallet", Mode = "click", Action = "Drop", A = "", B = "" }
		end
		return info("Delivery pallet. Parts you order land here.")
	elseif kind == "Pad" then
		if carriedOfKind("Rack") then
			return { Key = "PlaceKit|" .. slot, Text = "Click to set the Rack Kit down here", Mode = "click", Action = "PlaceKit", A = slot, B = "" }
		end
		return info("Empty rack spot. Order a Rack Kit at the computer and carry it here.")
	elseif kind == "Rack" then
		if inst:GetAttribute("Built") == false then
			local step = ((inst:GetAttribute("Progress") :: number?) or 0) + 1
			return { Key = "Assemble|" .. slot .. "|", Text = `Hold to assemble the rack  (step {step}/{Config.Build.AssembleSteps})`, Mode = "hold", Action = "Assemble", A = slot, B = "", Duration = Config.Build.AssembleStepTime }
		end
		return info("")
	elseif kind == "Bay" then
		local bayId = inst:GetAttribute("Bay") :: string
		local bay = Config.GetBay(bayId)
		local part = Config.GetPart(inst:GetAttribute("PartId"))
		if not bay then
			return info("")
		end
		if not part then
			local have = carriedOfKind(bay.Kind)
			if have and not removing then
				return { Key = `Insert|{slot}|{bayId}`, Text = `Click to slot in the {have.Name}`, Mode = "click", Action = "Insert", A = slot, B = bayId }
			end
			return info(`Empty {KIND_NAMES[bay.Kind]} bay`)
		end
		if removing then
			return { Key = `Pull|{slot}|{bayId}`, Text = `Hold to pull out the {part.Name}`, Mode = "hold", Action = "Pull", A = slot, B = bayId, Duration = Config.Build.PullTime }
		end
		local have = carriedOfKind(bay.Kind, part.Id)
		if have and have.Id ~= part.Id and inst:GetAttribute("Seated") == true then
			return { Key = `Swap|{slot}|{bayId}`, Text = `Hold to swap in the {have.Name}  (the {part.Name} comes out, cables stay)`, Mode = "hold", Action = "Swap", A = slot, B = bayId, Duration = Config.Build.SwapTime }
		elseif inst:GetAttribute("Seated") ~= true then
			return { Key = `Push|{slot}|{bayId}`, Text = `Hold to push in the {part.Name}`, Mode = "hold", Action = "Push", A = slot, B = bayId, Duration = Config.Build.PushTime[bay.Kind] }
		end
		return info(`{part.Name}  ·  seated. (Remove tool pulls it out.)`)
	end
	return info("")
end

local handsParams = RaycastParams.new()
handsParams.FilterType = Enum.RaycastFilterType.Exclude

-- What the ray is pointing at and what using it would do
local function handsHover(ray: Ray): (Act?, Instance?)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not character or not root then
		return nil, nil
	end
	local ignore: { Instance } = { character, Fx.Folder() }
	local grid = Workspace:FindFirstChild("TileGrid")
	if grid then
		table.insert(ignore, grid)
	end
	handsParams.FilterDescendantsInstances = ignore
	local result = Workspace:Raycast(ray.Origin, ray.Direction * 300, handsParams)
	local inst: Instance? = if result then result.Instance else nil
	while inst and inst ~= Workspace do
		if inst:GetAttribute("Kind") then
			break
		end
		inst = inst.Parent
	end
	if not result or not inst or inst == Workspace or inst:GetAttribute("Owner") ~= floorOwner() then
		return nil, nil
	end
	local act = resolve(inst)
	if act.Mode ~= "none" then
		local away = result.Position - root.Position
		if Vector3.new(away.X, 0, away.Z).Magnitude > Config.Build.Reach then
			return info("Too far away. Walk closer."), inst
		end
	end
	return act, inst
end

-- Progress bar for hold actions
local holdBar = make("Frame", {
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -204),
	Size = UDim2.fromOffset(280, 12),
	BackgroundColor3 = Color3.fromRGB(20, 22, 28),
	BackgroundTransparency = 0.2,
	Visible = false,
	Parent = gui,
}, { corner(6) })
local holdFill = make("Frame", {
	Size = UDim2.fromScale(0, 1),
	BackgroundColor3 = GOOD,
	BorderSizePixel = 0,
	Parent = holdBar,
}, { corner(6) })

type Holding = { Act: Act, Start: number }
local holding: Holding? = nil
local hoverAct: Act? = nil
local pointerDown = false

local function stopHold()
	if holding then
		holding = nil
		holdBar.Visible = false
		holdRemote:FireServer("Stop")
	end
end

local function startHold(act: Act)
	holding = { Act = act, Start = os.clock() }
	holdFill.Size = UDim2.fromScale(0, 1)
	holdBar.Visible = true
	holdRemote:FireServer("Start", act.Action, act.A, act.B)
end

holdRemote.OnClientEvent:Connect(function(key: string, again: boolean, message: string?, ok: boolean)
	if message then
		toast(message, ok)
	end
	if ok then
		local action = string.split(key, "|")[1]
		if action == "Feed" then
			Sfx.Play(if message then "Online" else "Grab", if message then 0.7 else 1.6)
		elseif action == "Assemble" or action == "AssembleWheel" then
			Sfx.Play("Assemble")
			if not again then
				Sfx.Play("Seat") -- last step: the frame locks together
			end
		elseif action == "Push" then
			Sfx.Play("Seat")
		elseif action == "Replug" then
			Sfx.Play("Plug")
		else
			Sfx.Play("Slot")
		end
	end
	local h = holding
	if h and h.Act.Key == key then
		if again and pointerDown then
			h.Start = os.clock() -- next assembly step is already running on the server
		else
			holding = nil
			holdBar.Visible = false
			if again then
				holdRemote:FireServer("Stop")
			end
		end
	end
end)

local handsBusy = false
local function handsClick(ray: Ray)
	local act = handsHover(ray)
	if not act then
		return
	end
	if act.Mode == "none" then
		if act.Text ~= "" then
			toast(act.Text, false)
		end
		return
	end
	if act.Mode == "hold" then
		startHold(act)
		return
	end
	if act.Action == "OpenComputer" then
		Sfx.Play("Plug")
		Computer.Open()
		return
	end
	if handsBusy then
		return
	end
	handsBusy = true
	local ok, success, message = pcall(function()
		return actionRemote:InvokeServer(act.Action, act.A or "", act.B or "")
	end)
	handsBusy = false
	if ok then
		if success then
			local action = act.Action
			if action == "Port" then
				Sfx.Play(if message then "Plug" else "Grab") -- a message means the far end just went in
			elseif action == "Insert" or action == "PlaceKit" or action == "PlaceWheel" then
				Sfx.Play("Slot")
				local bay = if action == "Insert" then Config.GetBay(act.B) else nil
				if bay and pointerDown and not holding then
					-- Still holding the button: carry straight on and push the part home
					startHold({
						Key = `Push|{act.A}|{act.B}`,
						Text = "",
						Mode = "hold",
						Action = "Push",
						A = act.A,
						B = act.B,
						Duration = Config.Build.PushTime[bay.Kind],
					})
				end
			elseif action == "PutHamster" then
				Sfx.Play("Seat")
			elseif action == "TakeHamster" then
				Sfx.Play("Pick")
			elseif action == "PickUp" then
				Sfx.Play("Pick")
			else
				Sfx.Play("Drop")
			end
		end
		toast(message, success)
	else
		toast("Connection hiccup, try again", false)
	end
end

RunService.RenderStepped:Connect(function()
	local h = holding
	if h then
		if not pointerDown then
			stopHold()
		else
			-- The pointer is free to wander: a hold lasts as long as the button is down
			local now = os.clock()
			holdFill.Size = UDim2.fromScale(math.clamp((now - h.Start) / ((h.Act.Duration or 1) * (if h.Act.Action == "Feed" then 1 else (player:GetAttribute("HoldScale") :: number?) or 1)), 0, 1), 1)
		end
	end

	if not UserInputService.MouseEnabled or Computer.IsOpen() then
		setHover(nil)
		hoverAct = nil
		hintLabel.Text = ""
		return
	end
	local camera = Workspace.CurrentCamera
	local mouse = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	if handsMode() then
		local act, target = handsHover(ray)
		hoverAct = act
		setHover(if act and act.Mode ~= "none" then target else nil, GOOD)
		local text = if act then act.Text else ""
		if text == "" and currentTool then
			text = `{currentTool.Hint}   (Q to cancel)`
		end
		hintLabel.Text = text
		return
	end
	hoverAct = nil
	if not currentTool then
		setHover(nil)
		return
	end
	setHover(findTarget(ray))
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

local function operating(): boolean
	local id = player:GetAttribute("Operating")
	return id ~= nil and id ~= ""
end

local function shoot(ray: Ray)
	if operating() then
		return -- hands are on a turret's controls
	end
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
	-- skills: a faster trigger finger, a longer reach, and Overdrive while it lasts
	local overdrive = ((player:GetAttribute("OverdriveUntil") :: number?) or 0) > Workspace:GetServerTimeNow()
	nextShot = now + 1 / (weapon.FireRate * ((player:GetAttribute("GunRate") :: number?) or 1) * (if overdrive then 2 else 1))
	local range = weapon.Range * ((player:GetAttribute("GunRange") :: number?) or 1)

	local ignore: { Instance } = { character, Fx.Folder() }
	local grid = Workspace:FindFirstChild("TileGrid")
	if grid then
		table.insert(ignore, grid)
	end
	shotParams.FilterDescendantsInstances = ignore
	local result = Workspace:Raycast(ray.Origin, ray.Direction * 1000, shotParams)
	local from = muzzle.WorldPosition
	local aim = if result then result.Position else ray.Origin + ray.Direction * range
	if (aim - from).Magnitude > range then
		aim = from + (aim - from).Unit * range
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

	if weapon.Cone then
		-- a fan of pellets out to the gun's range; the server hits everything inside the cone
		local flatDir = (aim - from) * Vector3.new(1, 0, 1)
		flatDir = if flatDir.Magnitude > 0.1 then flatDir.Unit else Vector3.new(0, 0, -1)
		for i = -3, 3 do
			local angle = math.rad(weapon.Cone * i / 3) + (math.random() - 0.5) * 0.04
			local dir = CFrame.Angles(0, angle, 0):VectorToWorldSpace(flatDir)
			Fx.Tracer(from, from + dir * range * (0.8 + math.random() * 0.2), weapon.Color, 0.1)
		end
	else
		Fx.Tracer(from, aim, weapon.Color, if weapon.Splash > 0 then 0.35 else 0.12)
	end
	-- every gun has its own voice, with a little pitch scatter so bursts don't drone
	Sfx.Play(weapon.Sound or Sfx.Gun(weapon.Look), (0.96 + math.random() * 0.08) * (weapon.SoundSpeed or 1))
	if weapon.Splash > 0 and result then
		Sfx.PlayAt("Explosion", aim, 1.2)
	end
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
		if m:GetAttribute("Owner") == floorOwner() then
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

-- The turret you'd set down right now: the crate in your hands, with no tool out
local function carriedTurret(): any
	if currentTool ~= nil or Computer.IsOpen() or ((player:GetAttribute("Cable") :: string?) or "") ~= "" then
		return nil
	end
	local part = Config.GetPart(carried()[(player:GetAttribute("CarryActive") :: number?) or 1])
	return if part and part.Kind == "Turret" then Config.GetTurret(part.Id) else nil
end

local function updateGhost(ray: Ray)
	local tt = carriedTurret()
	local origin = player:GetAttribute("PlotOrigin") :: Vector3?
	if not tt or not origin then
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
	if not reason and ((player:GetAttribute("TurretCount") :: number?) or 0) >= ((player:GetAttribute("TurretMax") :: number?) or Config.TurretPermits[1].Max) then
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
	hintLabel.Text = if reason then `{tt.Name}: {reason}` else `Click the floor to deploy the {tt.Name}`
end

local placing = false
local function placeTurretAt(ray: Ray)
	local tt = carriedTurret()
	if not tt or placing then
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
		return actionRemote:InvokeServer("PlaceTurret", tt.Id, spot)
	end)
	placing = false
	if ok then
		if success then
			Sfx.Play("Seat")
		end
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
	local pointing = hoverAct ~= nil and hoverAct.Mode ~= "none" -- about to use something instead
	if carriedTurret() and not pointing and UserInputService.MouseEnabled then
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
	if operating() then
		return -- every click is the turret's trigger (see TurretControl)
	end
	if handsMode() then
		local ray = Workspace.CurrentCamera:ScreenPointToRay(screenPos.X, screenPos.Y)
		if carriedTurret() then
			local act = handsHover(ray)
			if not act or act.Mode == "none" then
				placeTurretAt(ray)
				return
			end
		end
		handsClick(ray)
		return
	end
	local tool = currentTool
	if not tool or busy then
		return
	end
	if tool.Id == "Gun" then
		shoot(Workspace.CurrentCamera:ScreenPointToRay(screenPos.X, screenPos.Y))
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
	if Computer.IsOpen() then
		if input.KeyCode == Enum.KeyCode.Q or input.KeyCode == Enum.KeyCode.Escape then
			Computer.Close()
		end
		return
	end
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.Q or input.KeyCode == Enum.KeyCode.Escape then
		if (player:GetAttribute("Cable") :: string?) ~= "" and player:GetAttribute("Cable") ~= nil then
			task.spawn(function()
				local ok, success, message = pcall(function()
					return actionRemote:InvokeServer("DropCable", "", "")
				end)
				if ok then
					toast(message, success)
				end
			end)
			return
		end
		selectTool(nil)
		return
	end
	if input.KeyCode == Enum.KeyCode.F then
		-- next gun of the ones this layer owns
		local owned = string.split((player:GetAttribute("Weapons") :: string?) or "", ",")
		if #owned > 1 then
			local at = table.find(owned, currentWeapon().Id) or 1
			local nextId = owned[at % #owned + 1]
			task.spawn(function()
				local ok, success, name = pcall(function()
					return actionRemote:InvokeServer("EquipWeapon", nextId, "")
				end)
				if ok and success then
					Sfx.Play("Grab")
					toast(name, true)
				end
			end)
		end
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
		pointerDown = true
		tryBuildAt(input.Position)
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		firing = false
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		pointerDown = false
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
local crewLabel = make("TextLabel", {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -8, 0, 8),
	Size = UDim2.fromOffset(78, 20),
	BackgroundColor3 = Color3.fromRGB(70, 140, 255),
	Font = Enum.Font.GothamBlack,
	TextScaled = true,
	TextColor3 = Color3.new(1, 1, 1),
	Text = "",
	Visible = false,
	Parent = raidPanel,
}, { corner(6), make("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4) }) })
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

-- Calls the next raid in early for a cut of the income the wait would have paid
local skipButton = make("TextButton", {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -8, 0, 36),
	Size = UDim2.fromOffset(104, 22),
	BackgroundColor3 = Color3.fromRGB(60, 170, 90),
	Font = Enum.Font.GothamBlack,
	TextScaled = true,
	TextColor3 = Color3.new(1, 1, 1),
	Text = "",
	Visible = false,
	AutoButtonColor = true,
	Parent = raidPanel,
}, { corner(6), make("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4), PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 2) }) })
local skipBusy = false
skipButton.Activated:Connect(function()
	if skipBusy then
		return
	end
	skipBusy = true
	local ok, success = pcall(function()
		return actionRemote:InvokeServer("SkipRaid", "", "")
	end)
	skipBusy = false
	Sfx.Play(if ok and success then "Buy" else "Error")
end)

-- Easy mode for the whole layer, beside the raid panel. Only between raids.
local easyButton = make("TextButton", {
	Position = UDim2.fromOffset(258, 64),
	Size = UDim2.fromOffset(72, 66),
	BackgroundColor3 = Color3.fromRGB(20, 22, 28),
	BackgroundTransparency = 0.15,
	Font = Enum.Font.GothamBlack,
	TextScaled = true,
	TextColor3 = Color3.new(1, 1, 1),
	Text = "",
	AutoButtonColor = true,
	Parent = gui,
}, { corner(12), make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }) })
local easyBusy = false
easyButton.Activated:Connect(function()
	if easyBusy then
		return
	end
	if player:GetAttribute("RaidState") == "Active" then
		toast("Not while the gnomes are here. Change it between raids.", false)
		Sfx.Play("Error")
		return
	end
	easyBusy = true
	local want = if player:GetAttribute("Easy") then "Normal" else "Easy"
	local ok, success, message = pcall(function()
		return actionRemote:InvokeServer("Difficulty", want, "")
	end)
	easyBusy = false
	Sfx.Play(if ok and success then "Buy" else "Error")
	if ok and not success and message then
		toast(message, false)
	end
end)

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
		if string.find(message, "grabbed your", 1, true) or string.find(message, "escaped with", 1, true) then
			Sfx.Play("GnomeLaugh")
		end
		toast(message, kind == "good")
	end
end)

local lastRaidState = ""
task.spawn(function()
	while true do
		local state = (player:GetAttribute("RaidState") :: string?) or "Calm"
		local threat = (player:GetAttribute("Threat") :: number?) or 0
		local compute = (player:GetAttribute("Compute") :: number?) or 0
		local crew = (player:GetAttribute("Crew") :: number?) or 1
		threatLabel.Text = `GNOME THREAT LV {threat}`
		-- raids are sized for everyone on the layer; say so
		crewLabel.Visible = crew > 1
		crewLabel.Text = `CREW x{crew}`
		threatLabel.Size = if crew > 1 then UDim2.new(1, -96, 0, 24) else UDim2.new(1, -20, 0, 24)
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
		-- "SKIP +$X": what the server will pay if the countdown is called off now
		local skipped = if state == "Calm" and compute > 0
			then ((player:GetAttribute("RaidAt") :: number?) or 0) - Workspace:GetServerTimeNow() - Config.GetDifficulty(player:GetAttribute("Easy") == true).Warning
			else 0
		local income = (player:GetAttribute("Income") :: number?) or 0
		skipButton.Visible = skipped >= Config.SkipRaid.MinSeconds
		if skipButton.Visible then
			skipButton.Text = `SKIP +{Format.Money(math.floor(income * skipped * Config.SkipRaid.Share))}`
		end
		raidLabel.Size = if skipButton.Visible then UDim2.new(1, -124, 0, 22) else UDim2.new(1, -20, 0, 22)
		local easy = player:GetAttribute("Easy") == true
		easyButton.Text = if easy then "EASY\nON" else "EASY\nOFF"
		easyButton.BackgroundColor3 = if easy then Color3.fromRGB(60, 170, 90) else Color3.fromRGB(20, 22, 28)
		easyButton.TextTransparency = if state == "Active" then 0.6 else 0
		-- Grab the gun when a raid kicks off, unless you're mid-build
		if state == "Active" and lastRaidState ~= "Active" and currentTool == nil and not pointerDown then
			selectTool(tools[1])
		end
		if state == "Active" and lastRaidState ~= "Active" and lastRaidState ~= "" then
			Sfx.Play("Alarm")
			Computer.Close() -- no shopping mid-raid: look up
		end
		if state == "Calm" and lastRaidState == "Active" then
			Sfx.Play("Victory")
		end
		lastRaidState = state
		task.wait(0.1)
	end
end)

-- ── What you're carrying ─────────────────────────────────────────────────

local carryPanel = make("Frame", {
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 12, 1, -12),
	Size = UDim2.fromOffset(240, 30),
	AutomaticSize = Enum.AutomaticSize.Y,
	BackgroundColor3 = Color3.fromRGB(20, 22, 28),
	BackgroundTransparency = 0.15,
	Parent = gui,
}, {
	corner(12),
	make("UIPadding", { PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8), PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
	make("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),
})
local carryTitle = make("TextLabel", {
	LayoutOrder = 0,
	Size = UDim2.new(1, 0, 0, 16),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextSize = 14,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Color3.new(1, 1, 1),
	Text = "",
	Parent = carryPanel,
})

local CABLE_LABELS = { Power = "Power cable", Net = "Network cable", Patch = "Patch cable" }
local function updateCarry()
	for _, child in carryPanel:GetChildren() do
		if child:IsA("GuiObject") and child ~= carryTitle then
			child:Destroy()
		end
	end
	local list = carried()
	local slots = (player:GetAttribute("CarrySlots") :: number?) or 1
	local active = (player:GetAttribute("CarryActive") :: number?) or 1
	carryTitle.Text = `CARRYING {#list}/{slots}`
	for i, id in list do
		local part = Config.GetPart(id)
		local chip = make("TextButton", {
			LayoutOrder = i,
			Size = UDim2.new(1, 0, 0, 24),
			BackgroundColor3 = if i == active then Color3.fromRGB(55, 60, 75) else Color3.fromRGB(38, 41, 50),
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = if part then part.Color else Color3.new(1, 1, 1),
			Text = (if part then part.Name else id) .. (if i == active and #list > 1 then "   (next to install)" else ""),
			Parent = carryPanel,
		}, { corner(6) })
		chip.Activated:Connect(function()
			pcall(function()
				actionRemote:InvokeServer("SetActive", tostring(i), "")
			end)
		end)
	end
	local cable = (player:GetAttribute("Cable") :: string?) or ""
	if cable ~= "" then
		make("TextLabel", {
			LayoutOrder = 100,
			Size = UDim2.new(1, 0, 0, 24),
			BackgroundColor3 = Color3.fromRGB(60, 50, 30),
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = Color3.fromRGB(255, 200, 90),
			Text = `{CABLE_LABELS[cable] or "Cable"} in hand  (Q to drop)`,
			Parent = carryPanel,
		}, { corner(6) })
	end
end
for _, attribute in { "Carry", "CarryActive", "CarrySlots", "Cable" } do
	player:GetAttributeChangedSignal(attribute):Connect(updateCarry)
end
updateCarry()

-- ── Boss bar and grab warning ────────────────────────────────────────────

local bossFrame = make("Frame", {
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 86),
	Size = UDim2.fromOffset(460, 40),
	BackgroundColor3 = Color3.fromRGB(20, 8, 8),
	BackgroundTransparency = 0.15,
	Visible = false,
	Parent = gui,
}, { corner(8), make("UIStroke", { Color = Color3.fromRGB(255, 60, 40), Thickness = 2 }) })
local bossName = make("TextLabel", {
	Position = UDim2.fromOffset(0, 2),
	Size = UDim2.new(1, 0, 0, 20),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextSize = 15,
	TextColor3 = Color3.fromRGB(255, 210, 90),
	Text = "",
	Parent = bossFrame,
})
local bossBack = make("Frame", {
	Position = UDim2.fromOffset(10, 25),
	Size = UDim2.new(1, -20, 0, 9),
	BackgroundColor3 = Color3.fromRGB(50, 14, 14),
	BorderSizePixel = 0,
	Parent = bossFrame,
}, { corner(4) })
local bossFill = make("Frame", {
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.fromRGB(255, 50, 40),
	BorderSizePixel = 0,
	Parent = bossBack,
}, { corner(4) })
local function updateBoss()
	local name = (player:GetAttribute("BossName") :: string?) or ""
	bossFrame.Visible = name ~= ""
	bossName.Text = string.upper(name)
	bossFill.Size = UDim2.fromScale(math.clamp((player:GetAttribute("BossHealth") :: number?) or 0, 0, 1), 1)
end
local lastBoss = (player:GetAttribute("BossName") :: string?) or ""
player:GetAttributeChangedSignal("BossName"):Connect(function()
	local name = (player:GetAttribute("BossName") :: string?) or ""
	if name ~= "" and lastBoss == "" then
		Sfx.Play("BossHorn")
	end
	lastBoss = name
	updateBoss()
end)
player:GetAttributeChangedSignal("BossHealth"):Connect(updateBoss)
updateBoss()

local grabLabel = make("TextLabel", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.66),
	Size = UDim2.fromOffset(0, 38),
	AutomaticSize = Enum.AutomaticSize.X,
	BackgroundColor3 = Color3.fromRGB(150, 20, 20),
	BackgroundTransparency = 0.1,
	Font = Enum.Font.GothamBlack,
	TextSize = 20,
	TextColor3 = Color3.new(1, 1, 1),
	Text = "",
	Visible = false,
	Parent = gui,
}, { corner(8), make("UIPadding", { PaddingLeft = UDim.new(0, 16), PaddingRight = UDim.new(0, 16) }) })
local function updateGrab()
	local n = (player:GetAttribute("Grabbed") :: number?) or 0
	grabLabel.Visible = n > 0
	grabLabel.Text = if n > 1 then `{n} GNOMES ON YOUR BACK - JUMP! JUMP! JUMP!` else "GNOME ON YOUR BACK - JUMP TO SHAKE IT OFF!"
end
local lastGrabbed = 0
player:GetAttributeChangedSignal("Grabbed"):Connect(function()
	local n = (player:GetAttribute("Grabbed") :: number?) or 0
	if n > lastGrabbed then
		Sfx.Play("Latch")
	end
	lastGrabbed = n
	updateGrab()
end)

-- The Matrix took your money and gave you a level
local lastMatrix = (player:GetAttribute("MatrixLevel") :: number?) or 0
player:GetAttributeChangedSignal("MatrixLevel"):Connect(function()
	local level = (player:GetAttribute("MatrixLevel") :: number?) or 0
	if level > lastMatrix and lastMatrix > 0 or level == 1 and lastMatrix == 0 then
		Sfx.Play("LevelUp")
	end
	lastMatrix = level
end)
updateGrab()


Computer.Init({ Gui = gui, Config = Config, Format = Format, Action = actionRemote, Sfx = Sfx })

updateButtons()
