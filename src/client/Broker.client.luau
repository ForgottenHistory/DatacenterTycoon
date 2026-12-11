--!strict
-- Mr. Nil's side of things on the client: he turns to watch you, and his
-- prompt opens the offer window (a few next-level crates, cheap, not many).

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Format = require(Shared:WaitForChild("Format")) :: any
local Sfx = require(script.Parent:WaitForChild("Sfx")) :: any

local player = Players.LocalPlayer
local action = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Action") :: RemoteFunction

local GREEN = Color3.fromRGB(150, 255, 190)
local DIM = Color3.fromRGB(110, 130, 120)
local LINES = {
	"You are early. Or I am. It evens out.",
	"These fell off the back of a level you have not reached.",
	"The owner of this building does not need to hear about this.",
	"I keep very little stock. It keeps the conversations short.",
	"Take your time. I have exactly as much of it as you do.",
	"Everything here is real. I mention it because you looked unsure.",
}

local function make(class: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(class)
	for key, value in props do
		if key ~= "Parent" then
			(inst :: any)[key] = value
		end
	end
	for _, child in children or {} do
		child.Parent = inst
	end
	inst.Parent = props.Parent
	return inst
end

local gui = make("ScreenGui", { Name = "Broker", ResetOnSpawn = false, DisplayOrder = 20, Enabled = false, Parent = player:WaitForChild("PlayerGui") })
local window = make("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(560, 330),
	BackgroundColor3 = Color3.fromRGB(10, 12, 12),
	BorderSizePixel = 0,
	Parent = gui,
}, { make("UICorner", { CornerRadius = UDim.new(0, 6) }), make("UIStroke", { Color = GREEN, Thickness = 1.5, Transparency = 0.3 }) })
make("TextLabel", {
	Position = UDim2.fromOffset(20, 12),
	Size = UDim2.new(1, -70, 0, 22),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextSize = 18,
	TextColor3 = GREEN,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "MR. NIL",
	Parent = window,
})
local speech = make("TextLabel", {
	Position = UDim2.fromOffset(20, 36),
	Size = UDim2.new(1, -40, 0, 36),
	BackgroundTransparency = 1,
	Font = Enum.Font.Gotham,
	TextSize = 14,
	TextColor3 = Color3.fromRGB(215, 225, 220),
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Top,
	TextWrapped = true,
	Text = "",
	Parent = window,
})
local close = make("TextButton", {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -12, 0, 10),
	Size = UDim2.fromOffset(28, 26),
	BackgroundColor3 = Color3.fromRGB(30, 36, 34),
	Font = Enum.Font.GothamBold,
	TextSize = 14,
	TextColor3 = GREEN,
	Text = "X",
	Parent = window,
}, { make("UICorner", { CornerRadius = UDim.new(0, 4) }) })
local list = make("Frame", { Position = UDim2.fromOffset(20, 80), Size = UDim2.new(1, -40, 0, 200), BackgroundTransparency = 1, Parent = window })
local footer = make("TextLabel", {
	Position = UDim2.new(0, 20, 1, -38),
	Size = UDim2.new(1, -40, 0, 26),
	BackgroundTransparency = 1,
	Font = Enum.Font.Gotham,
	TextSize = 13,
	TextColor3 = DIM,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "",
	Parent = window,
})

local message = ""
local busy = false

local function offers(): { any }
	local raw = player:GetAttribute("BrokerOffers")
	if type(raw) ~= "string" or raw == "" then
		return {}
	end
	local ok, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
	return if ok and type(decoded) == "table" then decoded else {}
end

local function render()
	for _, child in list:GetChildren() do
		child:Destroy()
	end
	local cash = (player:GetAttribute("Cash") :: number?) or 0
	for i, offer in offers() do
		local part = Config.GetPart(offer.Id)
		if not part then
			continue
		end
		local gone = offer.Left <= 0
		local row = make("Frame", {
			Position = UDim2.fromOffset(0, (i - 1) * 66),
			Size = UDim2.new(1, 0, 0, 58),
			BackgroundColor3 = Color3.fromRGB(20, 25, 24),
			BorderSizePixel = 0,
			Parent = list,
		}, { make("UICorner", { CornerRadius = UDim.new(0, 4) }) })
		make("Frame", { Position = UDim2.fromOffset(10, 13), Size = UDim2.fromOffset(32, 32), BackgroundColor3 = part.Color, BorderSizePixel = 0, Parent = row })
		make("TextLabel", {
			Position = UDim2.fromOffset(54, 8),
			Size = UDim2.new(1, -250, 0, 20),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 15,
			TextColor3 = if gone then DIM else Color3.new(1, 1, 1),
			TextXAlignment = Enum.TextXAlignment.Left,
			Text = part.Name,
			Parent = row,
		})
		local saving = math.floor((1 - offer.Price / math.max(offer.Full, 1)) * 100 + 0.5)
		make("TextLabel", {
			Position = UDim2.fromOffset(54, 30),
			Size = UDim2.new(1, -250, 0, 18),
			BackgroundTransparency = 1,
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = DIM,
			TextXAlignment = Enum.TextXAlignment.Left,
			Text = if gone then "Sold out" else `Matrix Lv {part.Level or 0} goods   -   {offer.Left} left   -   {saving}% off`,
			Parent = row,
		})
		make("TextLabel", {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -110, 0, 8),
			Size = UDim2.fromOffset(120, 20),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 16,
			TextColor3 = if gone then DIM elseif cash >= offer.Price then GREEN else Color3.fromRGB(255, 110, 110),
			TextXAlignment = Enum.TextXAlignment.Right,
			Text = Format.Money(offer.Price),
			Parent = row,
		})
		make("TextLabel", {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -110, 0, 30),
			Size = UDim2.fromOffset(120, 18),
			BackgroundTransparency = 1,
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = DIM,
			TextXAlignment = Enum.TextXAlignment.Right,
			RichText = true,
			Text = `<s>{Format.Money(offer.Full)}</s>`,
			Parent = row,
		})
		local buy = make("TextButton", {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.fromOffset(88, 34),
			BackgroundColor3 = if gone then Color3.fromRGB(30, 34, 33) else Color3.fromRGB(40, 110, 75),
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = Color3.new(1, 1, 1),
			Text = if gone then "-" else "Take it",
			AutoButtonColor = not gone,
			Parent = row,
		}, { make("UICorner", { CornerRadius = UDim.new(0, 4) }) })
		buy.Activated:Connect(function()
			if gone or busy then
				return
			end
			busy = true
			local ok, text = action:InvokeServer("BrokerBuy", tostring(i))
			busy = false
			message = if type(text) == "string" then text else ""
			pcall(function()
				Sfx.Play(if ok then "Buy" else "Error")
			end)
			render()
		end)
	end
	local left = math.max(((player:GetAttribute("BrokerUntil") :: number?) or 0) - Workspace:GetServerTimeNow(), 0)
	footer.Text = if message ~= "" then message else `He will be gone in about {math.ceil(left)} s. Crates go to your delivery pallet.`
end

local function brokerModel(): Model?
	for _, model in CollectionService:GetTagged("Broker") do
		if model:IsA("Model") and model:IsDescendantOf(Workspace) then
			return model
		end
	end
	return nil
end

local function open()
	if #offers() == 0 then
		return
	end
	message = ""
	speech.Text = `"{LINES[math.random(1, #LINES)]}"`
	gui.Enabled = true
	render()
end

close.Activated:Connect(function()
	gui.Enabled = false
end)

ProximityPromptService.PromptTriggered:Connect(function(prompt)
	local model = prompt:FindFirstAncestorOfClass("Model")
	if model and CollectionService:HasTag(model, "Broker") then
		open()
	end
end)

local wasHere = #offers() > 0
player:GetAttributeChangedSignal("BrokerOffers"):Connect(function()
	local here = #offers() > 0
	if here and not wasHere then
		Sfx.Play("BrokerArrive")
	end
	wasHere = here
	if gui.Enabled then
		if #offers() == 0 then
			gui.Enabled = false
		else
			render()
		end
	end
end)
player:GetAttributeChangedSignal("Cash"):Connect(function()
	if gui.Enabled then
		render()
	end
end)

-- He turns, unhurried, to keep facing you. Walk off and the window shuts.
local rest: { [Model]: CFrame } = {}
local yaw: { [Model]: number } = {}
local nextTick = 0
RunService.RenderStepped:Connect(function(dt)
	local model = brokerModel()
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not model or not model.PrimaryPart then
		if gui.Enabled then
			gui.Enabled = false
		end
		return
	end
	local base = rest[model]
	if not base then
		base = model:GetPivot()
		rest[model] = base
		yaw[model] = 0
	end
	if root then
		local rel = base:PointToObjectSpace(root.Position)
		local want = math.atan2(-rel.X, -rel.Z)
		local diff = (want - yaw[model] + math.pi) % (math.pi * 2) - math.pi
		yaw[model] += math.clamp(diff, -1.2 * dt, 1.2 * dt)
		model:PivotTo(base * CFrame.Angles(0, yaw[model], 0))
		if gui.Enabled and (root.Position - base.Position).Magnitude > Config.Broker.Reach + 8 then
			gui.Enabled = false
		end
	end
	if gui.Enabled and os.clock() >= nextTick and message == "" then
		nextTick = os.clock() + 1
		render()
	end
end)
