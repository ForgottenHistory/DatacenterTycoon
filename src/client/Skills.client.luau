--!strict
-- Skills: the level chip on the HUD, the four trees (K, or click the chip),
-- and the bar of abilities you have learned (R, T, Y, H, or click). The
-- server owns all of it; this shows the player's attributes and asks.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any
local Sfx = require(script.Parent:WaitForChild("Sfx")) :: any
local remotes = ReplicatedStorage:WaitForChild("Remotes")
local actionRemote = remotes:WaitForChild("Action") :: RemoteFunction
local abilityRemote = remotes:WaitForChild("Ability") :: RemoteEvent

local player = Players.LocalPlayer
local rules = Config.SkillRules

local PANEL = Color3.fromRGB(20, 22, 28)
local CARD = Color3.fromRGB(34, 37, 46)
local DIM = Color3.fromRGB(120, 125, 140)
local WHITE = Color3.new(1, 1, 1)
local GOLD = Color3.fromRGB(255, 210, 90)

local function make(class: string, props: { [string]: any }): any
	local inst = Instance.new(class)
	for key, value in props do
		if key ~= "Parent" then
			(inst :: any)[key] = value
		end
	end
	inst.Parent = props.Parent
	return inst
end

local function round(parent: Instance, radius: number)
	make("UICorner", { CornerRadius = UDim.new(0, radius), Parent = parent })
end

local gui = make("ScreenGui", {
	Name = "SkillsGui",
	ResetOnSpawn = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	DisplayOrder = 5,
	Parent = player:WaitForChild("PlayerGui"),
})

-- ── State ────────────────────────────────────────────────────────────────

local function owned(): { string }
	local text = (player:GetAttribute("Skills") :: string?) or ""
	return if text == "" then {} else string.split(text, ",")
end

local function num(name: string): number
	return (player:GetAttribute(name) :: number?) or 0
end

local function inTree(list: { string }, tree: string): number
	local n = 0
	for _, id in list do
		local skill = Config.GetSkill(id)
		if skill and skill.Tree == tree then
			n += 1
		end
	end
	return n
end

-- ── Level chip ───────────────────────────────────────────────────────────

local chip = make("TextButton", {
	Position = UDim2.fromOffset(10, 178),
	Size = UDim2.fromOffset(216, 44),
	BackgroundColor3 = PANEL,
	BackgroundTransparency = 0.1,
	AutoButtonColor = true,
	Text = "",
	Parent = gui,
})
round(chip, 8)
local chipTitle = make("TextLabel", {
	Position = UDim2.fromOffset(10, 4),
	Size = UDim2.new(1, -20, 0, 20),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 14,
	TextColor3 = WHITE,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "SKILLS",
	Parent = chip,
})
local chipBar = make("Frame", {
	Position = UDim2.fromOffset(10, 28),
	Size = UDim2.new(1, -20, 0, 8),
	BackgroundColor3 = Color3.fromRGB(50, 54, 66),
	BorderSizePixel = 0,
	Parent = chip,
})
round(chipBar, 4)
local chipFill = make("Frame", {
	Size = UDim2.fromScale(0, 1),
	BackgroundColor3 = GOLD,
	BorderSizePixel = 0,
	Parent = chipBar,
})
round(chipFill, 4)

-- ── The trees ────────────────────────────────────────────────────────────

local panel = make("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(900, 560),
	BackgroundColor3 = PANEL,
	BackgroundTransparency = 0.03,
	Visible = false,
	Parent = gui,
})
round(panel, 12)
make("UISizeConstraint", { MaxSize = Vector2.new(900, 560), Parent = panel })
local scale = make("UIScale", { Parent = panel })
local header = make("TextLabel", {
	Position = UDim2.fromOffset(20, 10),
	Size = UDim2.new(1, -120, 0, 30),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextSize = 22,
	TextColor3 = WHITE,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "SKILLS",
	Parent = panel,
})
local close = make("TextButton", {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -12, 0, 10),
	Size = UDim2.fromOffset(34, 30),
	BackgroundColor3 = Color3.fromRGB(190, 60, 60),
	Font = Enum.Font.GothamBold,
	TextSize = 16,
	TextColor3 = WHITE,
	Text = "X",
	Parent = panel,
})
round(close, 6)

local refresh: () -> ()

type Node = { Skill: any, Button: TextButton, Stroke: UIStroke, Tag: TextLabel }
local nodes: { Node } = {}
local selected: string? = nil
local treeColors: { [string]: Color3 } = {}
local treeCounts: { [string]: TextLabel } = {}

local COLUMN_W, NODE_W, NODE_H, ROW_H = 212, 96, 58, 68
for i, tree in Config.SkillTrees do
	treeColors[tree.Id] = tree.Color
	local column = make("Frame", {
		Position = UDim2.fromOffset(16 + (i - 1) * (COLUMN_W + 6), 48),
		Size = UDim2.fromOffset(COLUMN_W, 398),
		BackgroundColor3 = CARD,
		BackgroundTransparency = 0.2,
		Parent = panel,
	})
	round(column, 8)
	make("TextLabel", {
		Position = UDim2.fromOffset(0, 6),
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBlack,
		TextSize = 17,
		TextColor3 = tree.Color,
		Text = string.upper(tree.Name),
		Parent = column,
	})
	treeCounts[tree.Id] = make("TextLabel", {
		Position = UDim2.fromOffset(6, 28),
		Size = UDim2.new(1, -12, 0, 16),
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = DIM,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Text = tree.Blurb,
		Parent = column,
	})
	local rows: { [number]: { any } } = {}
	for _, skill in Config.Skills do
		if skill.Tree == tree.Id then
			rows[skill.Row] = rows[skill.Row] or {}
			table.insert(rows[skill.Row], skill)
		end
	end
	for row, list in rows do
		for n, skill in list do
			local x = if #list == 1 then (COLUMN_W - NODE_W) / 2 else 7 + (n - 1) * (NODE_W + 6)
			local button = make("TextButton", {
				Position = UDim2.fromOffset(x, 50 + (row - 1) * ROW_H),
				Size = UDim2.fromOffset(NODE_W, NODE_H),
				BackgroundColor3 = CARD,
				AutoButtonColor = false,
				Font = Enum.Font.GothamBold,
				TextSize = 12,
				TextWrapped = true,
				TextColor3 = WHITE,
				Text = skill.Name,
				Parent = column,
			})
			round(button, if skill.Ability then 29 else 8)
			local stroke = make("UIStroke", { Thickness = 2, Color = DIM, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = button })
			local tag = make("TextLabel", {
				AnchorPoint = Vector2.new(0.5, 1),
				Position = UDim2.new(0.5, 0, 1, -3),
				Size = UDim2.new(1, 0, 0, 12),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamBold,
				TextSize = 9,
				TextColor3 = DIM,
				Text = if skill.Ability then "ABILITY" elseif skill.Crew then "CREW" else "",
				Parent = button,
			})
			local node: Node = { Skill = skill, Button = button, Stroke = stroke, Tag = tag }
			table.insert(nodes, node)
			button.Activated:Connect(function()
				selected = skill.Id
				Sfx.Play("Pick")
				refresh()
			end)
		end
	end
end

-- Footer: what the selected skill does, and the button that learns it
local footer = make("Frame", {
	Position = UDim2.fromOffset(16, 454),
	Size = UDim2.new(1, -32, 0, 92),
	BackgroundColor3 = CARD,
	BackgroundTransparency = 0.2,
	Parent = panel,
})
round(footer, 8)
local footName = make("TextLabel", {
	Position = UDim2.fromOffset(14, 8),
	Size = UDim2.new(1, -220, 0, 22),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack,
	TextSize = 17,
	TextColor3 = WHITE,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "Pick a skill",
	Parent = footer,
})
local footText = make("TextLabel", {
	Position = UDim2.fromOffset(14, 32),
	Size = UDim2.new(1, -220, 0, 34),
	BackgroundTransparency = 1,
	Font = Enum.Font.Gotham,
	TextSize = 13,
	TextWrapped = true,
	TextColor3 = Color3.fromRGB(215, 218, 228),
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Top,
	Text = "Kill gnomes to level up. Every level is one point. Each tree is learned top to bottom, and there are enough levels for two whole trees.",
	Parent = footer,
})
local footNote = make("TextLabel", {
	Position = UDim2.fromOffset(14, 68),
	Size = UDim2.new(1, -220, 0, 16),
	BackgroundTransparency = 1,
	Font = Enum.Font.GothamBold,
	TextSize = 11,
	TextColor3 = GOLD,
	TextXAlignment = Enum.TextXAlignment.Left,
	Text = "",
	Parent = footer,
})
local learn = make("TextButton", {
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -12, 0, 10),
	Size = UDim2.fromOffset(180, 42),
	BackgroundColor3 = Color3.fromRGB(70, 180, 100),
	Font = Enum.Font.GothamBlack,
	TextSize = 16,
	TextColor3 = WHITE,
	Text = "LEARN",
	Visible = false,
	Parent = footer,
})
round(learn, 8)
local reset = make("TextButton", {
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, -12, 1, -8),
	Size = UDim2.fromOffset(180, 24),
	BackgroundColor3 = Color3.fromRGB(60, 64, 78),
	Font = Enum.Font.GothamBold,
	TextSize = 12,
	TextColor3 = Color3.fromRGB(215, 218, 228),
	Text = "Reset all skills (free)",
	Parent = footer,
})
round(reset, 6)

-- ── Ability bar ──────────────────────────────────────────────────────────

local bar = make("Frame", {
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, -14, 1, -150),
	Size = UDim2.fromOffset(72, 0),
	AutomaticSize = Enum.AutomaticSize.Y,
	BackgroundTransparency = 1,
	Parent = gui,
})
make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, VerticalAlignment = Enum.VerticalAlignment.Bottom, Parent = bar })

type Slot = { Id: string, Button: TextButton, Cover: Frame, Time: TextLabel }
local slots: { Slot } = {}

local function aimPoint(): Vector3
	local camera = Workspace.CurrentCamera :: Camera
	local at = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(at.X, at.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character :: any }
	local hit = Workspace:Raycast(ray.Origin, ray.Direction * 500, params)
	return if hit then hit.Position else ray.Origin + ray.Direction * 80
end

local function use(id: string)
	if num("Cd_" .. id) > Workspace:GetServerTimeNow() then
		Sfx.Play("Error")
		return
	end
	abilityRemote:FireServer(id, aimPoint())
	Sfx.Play("TurretOn")
end

local function rebuildBar(list: { string })
	for _, slot in slots do
		slot.Button:Destroy()
	end
	table.clear(slots)
	local n = 0
	for _, id in list do
		local skill = Config.GetSkill(id)
		if skill and skill.Ability and n < #rules.AbilityKeys then
			n += 1
			local color = treeColors[skill.Tree] or WHITE
			local button = make("TextButton", {
				LayoutOrder = n,
				Size = UDim2.fromOffset(72, 62),
				BackgroundColor3 = PANEL,
				BackgroundTransparency = 0.1,
				Font = Enum.Font.GothamBold,
				TextSize = 11,
				TextWrapped = true,
				TextColor3 = WHITE,
				Text = skill.Name,
				ClipsDescendants = true,
				Parent = bar,
			})
			round(button, 10)
			make("UIStroke", { Thickness = 2, Color = color, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = button })
			make("TextLabel", {
				Position = UDim2.fromOffset(5, 2),
				Size = UDim2.fromOffset(20, 14),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamBlack,
				TextSize = 12,
				TextColor3 = color,
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = rules.AbilityKeys[n],
				Parent = button,
			})
			local cover = make("Frame", {
				AnchorPoint = Vector2.new(0, 1),
				Position = UDim2.fromScale(0, 1),
				Size = UDim2.fromScale(1, 0),
				BackgroundColor3 = Color3.new(0, 0, 0),
				BackgroundTransparency = 0.35,
				BorderSizePixel = 0,
				Parent = button,
			})
			local time = make("TextLabel", {
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamBlack,
				TextSize = 20,
				TextColor3 = WHITE,
				Text = "",
				ZIndex = 2,
				Parent = button,
			})
			table.insert(slots, { Id = id, Button = button, Cover = cover, Time = time })
			button.Activated:Connect(function()
				use(id)
			end)
		end
	end
end

RunService.Heartbeat:Connect(function()
	local now = Workspace:GetServerTimeNow()
	for _, slot in slots do
		local left = num("Cd_" .. slot.Id) - now
		local skill = Config.GetSkill(slot.Id)
		if left > 0 then
			slot.Cover.Size = UDim2.fromScale(1, math.clamp(left / (skill.Cooldown or 10), 0, 1))
			slot.Time.Text = tostring(math.ceil(left))
		elseif slot.Time.Text ~= "" then
			slot.Cover.Size = UDim2.fromScale(1, 0)
			slot.Time.Text = ""
		end
	end
end)

-- ── Drawing ──────────────────────────────────────────────────────────────

local lastBar = ""

refresh = function()
	local list = owned()
	local level, points = num("SkillLevel"), num("SkillPoints")
	local need = num("SkillNeed")
	chipTitle.Text = if points > 0 then `LEVEL {level}   {points} POINT{if points == 1 then "" else "S"}!  [K]` else `LEVEL {level}   SKILLS [K]`
	chipTitle.TextColor3 = if points > 0 then GOLD else WHITE
	chipFill.Size = UDim2.fromScale(if need > 0 then math.clamp(num("SkillXp") / need, 0, 1) else 1, 1)
	header.Text = if need > 0
		then `SKILLS    Level {level} of {rules.MaxLevel}    {points} point{if points == 1 then "" else "s"} to spend    ({num("SkillXp")}/{need} kills to the next)`
		else `SKILLS    Level {level} (max)    {points} point{if points == 1 then "" else "s"} to spend`

	local have: { [string]: boolean } = {}
	for _, id in list do
		have[id] = true
	end
	for _, tree in Config.SkillTrees do
		local n = inTree(list, tree.Id)
		treeCounts[tree.Id].Text = if n > 0 then `{n}/8 learned` else tree.Blurb
	end
	for _, node in nodes do
		local skill = node.Skill
		local color = treeColors[skill.Tree]
		local open = inTree(list, skill.Tree) >= skill.Needs
		if have[skill.Id] then
			node.Button.BackgroundColor3 = color:Lerp(Color3.new(0, 0, 0), 0.35)
			node.Button.TextColor3 = WHITE
			node.Stroke.Color = color
			node.Tag.TextColor3 = WHITE
		elseif open then
			node.Button.BackgroundColor3 = CARD
			node.Button.TextColor3 = WHITE
			node.Stroke.Color = if points > 0 then GOLD else DIM
			node.Tag.TextColor3 = DIM
		else
			node.Button.BackgroundColor3 = Color3.fromRGB(26, 28, 34)
			node.Button.TextColor3 = DIM
			node.Stroke.Color = Color3.fromRGB(50, 54, 66)
			node.Tag.TextColor3 = Color3.fromRGB(70, 74, 86)
		end
		node.Stroke.Thickness = if selected == skill.Id then 4 else 2
	end

	local skill = if selected then Config.GetSkill(selected) else nil
	if skill then
		footName.Text = skill.Name
		footName.TextColor3 = treeColors[skill.Tree]
		footText.Text = skill.Text
		local notes = {}
		if skill.Ability then
			table.insert(notes, `ABILITY  ·  {skill.Cooldown}s cooldown`)
		end
		if skill.Crew then
			table.insert(notes, "CREW: helps the whole layer; two players with it get nothing extra")
		end
		local missing = skill.Needs - inTree(list, skill.Tree)
		if have[skill.Id] then
			table.insert(notes, "LEARNED")
		elseif missing > 0 then
			table.insert(notes, `Learn {missing} more above it first`)
		elseif points < 1 then
			table.insert(notes, "No points: kill gnomes to level up")
		end
		footNote.Text = table.concat(notes, "    ")
		learn.Visible = not have[skill.Id] and missing <= 0 and points > 0
	else
		learn.Visible = false
	end

	local barKey = table.concat(list, ",")
	if barKey ~= lastBar then
		lastBar = barKey
		rebuildBar(list)
	end
end

local function call(action: string, id: string)
	task.spawn(function()
		local ok, success, message = pcall(function()
			return actionRemote:InvokeServer(action, id, "")
		end)
		if ok and success then
			Sfx.Play("Seat")
		else
			Sfx.Play("Error")
			if ok and message then
				footNote.Text = tostring(message)
			end
		end
	end)
end

learn.Activated:Connect(function()
	if selected then
		call("BuySkill", selected)
	end
end)
reset.Activated:Connect(function()
	call("ResetSkills", "")
end)

local function fit()
	local camera = Workspace.CurrentCamera
	local view = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	scale.Scale = math.min(1, (view.X - 20) / 900, (view.Y - 20) / 560)
end

local function toggle(open: boolean?)
	panel.Visible = if open == nil then not panel.Visible else open
	if panel.Visible then
		fit()
		refresh()
	end
end
chip.Activated:Connect(function()
	toggle()
end)
close.Activated:Connect(function()
	toggle(false)
end)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or input.UserInputType ~= Enum.UserInputType.Keyboard then
		return
	end
	if input.KeyCode == Enum.KeyCode.K then
		toggle()
		return
	end
	for i, key in rules.AbilityKeys do
		if input.KeyCode.Name == key and slots[i] then
			use(slots[i].Id)
			return
		end
	end
end)

for _, name in { "Skills", "SkillLevel", "SkillPoints", "SkillXp", "SkillNeed" } do
	player:GetAttributeChangedSignal(name):Connect(refresh)
end
refresh()
