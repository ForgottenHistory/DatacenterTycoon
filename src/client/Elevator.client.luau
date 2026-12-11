--!strict
-- The elevator between layers. Every datacenter is a layer; the booth's panel
-- lists them, and riding to someone else's makes you their co-op partner for as
-- long as you stay. Its tune plays inside the cabin and all through the ride.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config")) :: any
local Sfx = require(script.Parent:WaitForChild("Sfx")) :: any

local player = Players.LocalPlayer
local remotes = ReplicatedStorage:WaitForChild("Remotes")
local action = remotes:WaitForChild("Action") :: RemoteFunction
local effects = remotes:WaitForChild("Effects") :: RemoteEvent
local records = ReplicatedStorage:WaitForChild("Floors")

local BRASS = Color3.fromRGB(232, 190, 104)
local AMBER = Color3.fromRGB(255, 170, 60)
local STEEL = Color3.fromRGB(34, 37, 44)
local PLATE = Color3.fromRGB(48, 52, 62)
local DIM = Color3.fromRGB(150, 150, 160)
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

local playerGui = player:WaitForChild("PlayerGui")
local gui = make("ScreenGui", { Name = "Elevator", ResetOnSpawn = false, DisplayOrder = 20, Enabled = false, Parent = playerGui })
local window = make("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(560, 400),
	BackgroundColor3 = STEEL,
	BorderSizePixel = 0,
	Parent = gui,
}, { make("UICorner", { CornerRadius = UDim.new(0, 6) }), make("UIStroke", { Color = BRASS, Thickness = 2, Transparency = 0.2 }) })
make("TextLabel", {
	Position = UDim2.fromOffset(20, 12),
	Size = UDim2.new(1, -70, 0, 22),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextSize = 18,
	TextColor3 = BRASS,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "ELEVATOR",
	Parent = window,
})
local here = make("TextLabel", {
	Position = UDim2.fromOffset(20, 36),
	Size = UDim2.new(1, -40, 0, 34),
	BackgroundTransparency = 1,
	Font = Enum.Font.Gotham,
	TextSize = 13,
	TextColor3 = Color3.fromRGB(225, 225, 230),
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Top,
	TextWrapped = true,
	Text = "",
	Parent = window,
})
-- Modal: frees the mouse while the panel is up
local close = make("TextButton", {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -12, 0, 10),
	Size = UDim2.fromOffset(28, 26),
	BackgroundColor3 = PLATE,
	Font = Enum.Font.GothamBold,
	TextSize = 14,
	TextColor3 = BRASS,
	Modal = true,
	Text = "X",
	Parent = window,
}, { make("UICorner", { CornerRadius = UDim.new(0, 4) }) })
local list = make("ScrollingFrame", {
	Position = UDim2.fromOffset(20, 76),
	Size = UDim2.new(1, -40, 0, 226),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollBarThickness = 6,
	ScrollBarImageColor3 = BRASS,
	Parent = window,
}, { make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }) })
local dismiss = make("TextButton", {
	Position = UDim2.new(0, 20, 1, -84),
	Size = UDim2.fromOffset(190, 26),
	BackgroundColor3 = PLATE,
	Font = Enum.Font.GothamBold,
	TextSize = 13,
	TextColor3 = BRASS,
	Text = "Send partners home",
	Visible = false,
	Parent = window,
}, { make("UICorner", { CornerRadius = UDim.new(0, 4) }) })
local footer = make("TextLabel", {
	Position = UDim2.new(0, 20, 1, -46),
	Size = UDim2.new(1, -40, 0, 36),
	BackgroundTransparency = 1,
	Font = Enum.Font.Gotham,
	TextSize = 13,
	TextColor3 = DIM,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Top,
	TextWrapped = true,
	Text = "",
	Parent = window,
})

local message = ""
local busy = false
local riding = false

local function attr(name: string): number
	return (player:GetAttribute(name) :: number?) or 0
end

local function sorted(): { Instance }
	local all = records:GetChildren()
	table.sort(all, function(a, b)
		return ((a:GetAttribute("Index") :: number?) or 0) < ((b:GetAttribute("Index") :: number?) or 0)
	end)
	return all
end

local function recordFor(index: number): Instance?
	return records:FindFirstChild(tostring(index))
end

local function waveName(): string?
	local wave = Config.GetWave(workspace:GetAttribute("WorldWave"))
	return if wave then wave.Name else nil
end

local function call(name: string, slot: string)
	if busy or riding then
		return
	end
	busy = true
	local ok, success, text = pcall(function()
		return action:InvokeServer(name, slot, "")
	end)
	busy = false
	message = if ok and type(text) == "string" then text elseif ok then "" else "Connection hiccup, try again"
	if not (ok and success) then
		Sfx.Play("Error")
	end
end

local render: () -> ()
local drawn = ""

-- Everything the panel shows, as one string: it is only redrawn when this changes
local function signature(): string
	local parts = { tostring(attr("OnFloor")), tostring(attr("HomeFloor")), tostring(workspace:GetAttribute("WorldWave")), message }
	for _, record in sorted() do
		for _, name in { "Index", "HostName", "Level", "Crew", "Raid" } do
			table.insert(parts, tostring(record:GetAttribute(name)))
		end
	end
	return table.concat(parts, "|")
end

dismiss.Activated:Connect(function()
	Sfx.Play("Plug")
	call("Dismiss", "")
	render()
end)

function render()
	drawn = signature()
	for _, child in list:GetChildren() do
		if not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	local on, home = attr("OnFloor"), attr("HomeFloor")
	local onRecord = recordFor(on)
	local hostName = if onRecord then onRecord:GetAttribute("HostName") else "?"
	local sky = waveName()
	here.Text = (if on == home then `You are on LAYER {on}, your own.` else `You are on LAYER {on}, {hostName}'s. You share it while you stay.`)
		.. (if sky then `\nOver every layer right now: {string.upper(sky)}.` else "\nThe weather is ordinary on every layer.")

	for order, record in sorted() do
		local index = (record:GetAttribute("Index") :: number?) or 0
		local crew = (record:GetAttribute("Crew") :: number?) or 0
		local mine = index == home
		local current = index == on
		local row = make("Frame", {
			LayoutOrder = order,
			Size = UDim2.new(1, -8, 0, 50),
			BackgroundColor3 = PLATE,
			BorderSizePixel = 0,
			Parent = list,
		}, { make("UICorner", { CornerRadius = UDim.new(0, 4) }) })
		make("TextLabel", {
			Position = UDim2.fromOffset(10, 0),
			Size = UDim2.fromOffset(56, 50),
			BackgroundTransparency = 1,
			Font = Enum.Font.Code,
			TextSize = 30,
			TextColor3 = if current then AMBER else BRASS,
			Text = tostring(index),
			Parent = row,
		})
		make("TextLabel", {
			Position = UDim2.fromOffset(74, 7),
			Size = UDim2.new(1, -200, 0, 18),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 15,
			TextColor3 = Color3.fromRGB(240, 240, 240),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Text = if mine then "Your datacenter" else `{record:GetAttribute("HostName")}'s datacenter`,
			Parent = row,
		})
		local raid = record:GetAttribute("Raid")
		make("TextLabel", {
			Position = UDim2.fromOffset(74, 27),
			Size = UDim2.new(1, -200, 0, 16),
			BackgroundTransparency = 1,
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = if raid == "Active" then Color3.fromRGB(255, 110, 110) else DIM,
			TextXAlignment = Enum.TextXAlignment.Left,
			Text = `Matrix level {record:GetAttribute("Level") or 0}  ·  {if crew == 0 then "nobody there" elseif crew == 1 then "1 player" else `{crew} players`}`
				.. (if raid == "Active" then "  ·  UNDER RAID" elseif raid == "Incoming" then "  ·  raid incoming" else ""),
			Parent = row,
		})
		local full = crew >= Config.Elevator.MaxCrew
		local blocked = not mine and full
		local ride = make("TextButton", {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.fromOffset(104, 30),
			BackgroundColor3 = if current or blocked then STEEL else BRASS,
			AutoButtonColor = not (current or blocked),
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = if current or blocked then DIM else Color3.fromRGB(30, 24, 10),
			Text = if current
				then "You are here"
				elseif full and not mine then "Full"
				elseif mine then "Go home"
				else "Ask to join",
			Parent = row,
		}, { make("UICorner", { CornerRadius = UDim.new(0, 4) }) })
		if not current and not blocked then
			ride.Activated:Connect(function()
				call("Ride", tostring(record:GetAttribute("Host")))
				render()
			end)
		end
	end

	local homeRecord = recordFor(home)
	dismiss.Visible = on == home and homeRecord ~= nil and ((homeRecord:GetAttribute("Crew") :: number?) or 0) > 1
	footer.Text = if message ~= "" then message else "Ask to join a layer and its host has to say yes. Then you are partners there: same cash, same upgrades, same gnomes. Your own layer sleeps until you come back."
end

close.Activated:Connect(function()
	gui.Enabled = false
end)

-- My layer's booth (the one whose owner hosts the layer I'm standing on)
local function booth(): Model?
	local owner = player:GetAttribute("FloorOwner")
	for _, model in CollectionService:GetTagged("Elevator") do
		if model:IsA("Model") and model:GetAttribute("Owner") == owner and model:IsDescendantOf(workspace) then
			return model
		end
	end
	return nil
end

ProximityPromptService.PromptTriggered:Connect(function(prompt)
	local model = prompt:FindFirstAncestorOfClass("Model")
	if model and CollectionService:HasTag(model, "Elevator") and not riding then
		message = ""
		gui.Enabled = true
		Sfx.Play("Plug")
		render()
	end
end)

records.ChildAdded:Connect(function()
	if gui.Enabled then
		task.defer(render)
	end
end)
records.ChildRemoved:Connect(function()
	if gui.Enabled then
		task.defer(render)
	end
end)

-- ── The ride ─────────────────────────────────────────────────────────────

local rideGui = make("ScreenGui", { Name = "ElevatorRide", ResetOnSpawn = false, DisplayOrder = 80, IgnoreGuiInset = true, Enabled = false, Parent = playerGui })
local shade = make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(14, 12, 10), BackgroundTransparency = 1, BorderSizePixel = 0, Parent = rideGui })
local card = make("CanvasGroup", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(420, 250),
	BackgroundTransparency = 1,
	GroupTransparency = 1,
	Parent = shade,
})
local arrow = make("TextLabel", {
	Size = UDim2.new(1, 0, 0, 40),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextSize = 30,
	TextColor3 = AMBER,
	Text = "",
	Parent = card,
})
local dial = make("TextLabel", {
	Position = UDim2.fromOffset(0, 44),
	Size = UDim2.new(1, 0, 0, 120),
	BackgroundTransparency = 1,
	Font = Enum.Font.Code,
	TextSize = 110,
	TextColor3 = AMBER,
	Text = "",
	Parent = card,
})
local going = make("TextLabel", {
	Position = UDim2.fromOffset(0, 176),
	Size = UDim2.new(1, 0, 0, 24),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 18,
	TextColor3 = BRASS,
	Text = "",
	Parent = card,
})
make("TextLabel", {
	Position = UDim2.fromOffset(0, 206),
	Size = UDim2.new(1, 0, 0, 20),
	BackgroundTransparency = 1,
	Font = Enum.Font.Gotham,
	TextSize = 13,
	TextColor3 = DIM,
	Text = "Please enjoy the music.",
	Parent = card,
})

local function fade(to: number, seconds: number)
	local info = TweenInfo.new(seconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	TweenService:Create(shade, info, { BackgroundTransparency = to }):Play()
	TweenService:Create(card, info, { GroupTransparency = to }):Play()
end

local function ride(from: number, to: number, seconds: number, hostName: string)
	if riding then
		return
	end
	riding = true
	gui.Enabled = false
	local up = to > from
	arrow.Text = if up then "▲" else "▼"
	dial.Text = tostring(from)
	going.Text = if to == attr("HomeFloor") then "Going home" else `Going {if up then "up" else "down"} to {hostName}'s layer`
	rideGui.Enabled = true
	Sfx.SetLoop("Elevator", "ElevatorMusic", true)
	fade(0, 0.5)
	-- The dial counts through the layers in between (or just ticks, if they're neighbours)
	local steps = math.max(math.abs(to - from), 1)
	local started = os.clock()
	local travel = seconds - 1.6
	local shown = from
	while os.clock() - started < travel do
		local t = math.clamp((os.clock() - started - 0.6) / math.max(travel - 1.2, 0.1), 0, 1)
		local at = from + (if up then 1 else -1) * math.floor(t * steps + 0.5)
		if at ~= shown then
			shown = at
			dial.Text = tostring(at)
			Sfx.Play("Grab", 1.4)
		end
		task.wait(0.05)
	end
	dial.Text = tostring(to)
	Sfx.Play("Online", 1.5) -- ding
	arrow.Text = ""
	going.Text = `LAYER {to}`
	task.wait(0.8)
	fade(1, 0.7)
	task.wait(0.7)
	rideGui.Enabled = false
	riding = false -- the tune carries on for as long as you stand in the cabin
end

-- ── Someone asks to join ─────────────────────────────────────────────────

local askGui = make("ScreenGui", { Name = "JoinAsk", ResetOnSpawn = false, DisplayOrder = 60, Parent = playerGui })
local asks = make("Frame", {
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 176), -- under the cash and the boss bar
	Size = UDim2.fromOffset(420, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	BackgroundTransparency = 1,
	Parent = askGui,
}, { make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 6) }) })

local function ask(userId: number, name: string, seconds: number)
	local old = asks:FindFirstChild(tostring(userId))
	if old then
		old:Destroy()
	end
	local box = make("Frame", {
		Name = tostring(userId),
		Size = UDim2.new(1, 0, 0, 92),
		BackgroundColor3 = STEEL,
		BorderSizePixel = 0,
		Parent = asks,
	}, { make("UICorner", { CornerRadius = UDim.new(0, 6) }), make("UIStroke", { Color = BRASS, Thickness = 2, Transparency = 0.2 }) })
	make("TextLabel", {
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.new(1, -28, 0, 20),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = BRASS,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = `{name} is in the elevator, asking to join you`,
		Parent = box,
	})
	make("TextLabel", {
		Position = UDim2.fromOffset(14, 28),
		Size = UDim2.new(1, -28, 0, 18),
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = DIM,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "A partner spends your cash, builds on your layer and fights your gnomes.",
		Parent = box,
	})
	local done = false
	local function answer(yes: boolean)
		if done then
			return
		end
		done = true
		box:Destroy()
		Sfx.Play(if yes then "Online" else "Grab")
		task.spawn(function()
			pcall(function()
				action:InvokeServer("Answer", tostring(userId), if yes then "Yes" else "No")
			end)
		end)
	end
	-- Modal: frees the mouse so the buttons can be clicked mid-fight
	local yes = make("TextButton", {
		Position = UDim2.fromOffset(14, 54),
		Size = UDim2.fromOffset(190, 28),
		BackgroundColor3 = BRASS,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Color3.fromRGB(30, 24, 10),
		Modal = true,
		Text = "Let them in",
		Parent = box,
	}, { make("UICorner", { CornerRadius = UDim.new(0, 4) }) })
	local no = make("TextButton", {
		Position = UDim2.fromOffset(216, 54),
		Size = UDim2.fromOffset(190, 28),
		BackgroundColor3 = PLATE,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = BRASS,
		Text = `No ({seconds})`,
		Parent = box,
	}, { make("UICorner", { CornerRadius = UDim.new(0, 4) }) })
	yes.Activated:Connect(function()
		answer(true)
	end)
	no.Activated:Connect(function()
		answer(false)
	end)
	Sfx.Play("BrokerArrive", 1.3)
	-- no answer is a no
	task.spawn(function()
		for left = seconds, 1, -1 do
			if done then
				return
			end
			no.Text = `No ({left})`
			task.wait(1)
		end
		answer(false)
	end)
end

effects.OnClientEvent:Connect(function(kind: string, ...: any)
	if kind == "JoinAsk" then
		local userId, name, seconds = ...
		ask(userId, tostring(name), tonumber(seconds) or 30)
	elseif kind == "Ride" then
		local from, to, seconds, hostName = ...
		task.spawn(ride, from, to, seconds, tostring(hostName))
	end
end)

-- ── Co-op tag, and the tune in the cabin ─────────────────────────────────

local tagGui = make("ScreenGui", { Name = "Layer", ResetOnSpawn = false, DisplayOrder = 5, Parent = playerGui })
local tag = make("TextLabel", {
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 10, 1, -50), -- bottom left, over the carry bar
	Size = UDim2.fromOffset(0, 24),
	AutomaticSize = Enum.AutomaticSize.X,
	BackgroundColor3 = STEEL,
	BackgroundTransparency = 0.25,
	Font = Enum.Font.GothamBold,
	TextSize = 13,
	TextColor3 = BRASS,
	Text = "",
	Visible = false,
	Parent = tagGui,
}, { make("UICorner", { CornerRadius = UDim.new(0, 4) }), make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }) })

local function updateTag()
	local on, home, crew = attr("OnFloor"), attr("HomeFloor"), attr("Crew")
	local record = recordFor(on)
	if on ~= home and record then
		tag.Text = `CO-OP  ·  LAYER {on}, {record:GetAttribute("HostName")}'s datacenter  ·  {crew} here`
		tag.Visible = true
	elseif crew > 1 then
		tag.Text = `CO-OP  ·  {crew - 1} {if crew == 2 then "partner" else "partners"} on your layer`
		tag.Visible = true
	else
		tag.Visible = false
	end
end
for _, name in { "OnFloor", "HomeFloor", "Crew" } do
	player:GetAttributeChangedSignal(name):Connect(updateTag)
end
updateTag()

local nextTick = 0
RunService.Heartbeat:Connect(function()
	local now = os.clock()
	if now < nextTick then
		return
	end
	nextTick = now + 0.5
	local model = booth()
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local at = if model then model:GetPivot().Position else nil
	local dist = if root and at then (root.Position - at).Magnitude else math.huge
	-- The tune plays only inside the cabin (and all through a ride)
	local inside = false
	if model and root then
		local rel = model:GetPivot():PointToObjectSpace(root.Position)
		inside = math.abs(rel.X) < 4.4 and math.abs(rel.Z) < 4.2 and math.abs(rel.Y) < 12
	end
	Sfx.SetLoop("Elevator", "ElevatorMusic", inside or riding)
	if gui.Enabled then
		if dist > Config.Elevator.Reach + 8 then
			gui.Enabled = false
		elseif signature() ~= drawn then
			render()
		end
	end
end)
