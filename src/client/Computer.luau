--!strict
-- The desk computer: a chunky old desktop with three programs. Parts Shop and
-- Turrets order crates to the delivery pallet, Upgrades buys gear and bigger
-- network cores. Opens when you click the computer and closes when you walk off.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer

export type Deps = {
	Gui: ScreenGui,
	Config: any,
	Format: any,
	Action: RemoteFunction,
	Sfx: any,
}

local Computer = {}

local GREY = Color3.fromRGB(192, 192, 192)
local LIGHT = Color3.fromRGB(255, 255, 255)
local SHADE = Color3.fromRGB(128, 128, 128)
local DARK = Color3.fromRGB(0, 0, 0)
local NAVY = Color3.fromRGB(0, 0, 128)
local TEAL = Color3.fromRGB(0, 128, 128)
local BEIGE = Color3.fromRGB(214, 206, 184)
local OK_GREEN = Color3.fromRGB(0, 110, 30)
local BAD_RED = Color3.fromRGB(170, 0, 0)

local SCREEN_W, SCREEN_H = 860, 590
local BEZEL = 26
local TASKBAR = 32

local isOpen = false
local root: TextButton? = nil
local openHooks: { () -> () } = {}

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

-- The two-tone edge that makes a flat grey box look raised or pressed in
local function bevel(frame: GuiObject, raised: boolean)
	local a = if raised then LIGHT else SHADE
	local b = if raised then DARK else LIGHT
	local function edge(size: UDim2, position: UDim2, color: Color3)
		make("Frame", { Size = size, Position = position, BackgroundColor3 = color, BorderSizePixel = 0, ZIndex = frame.ZIndex + 1, Parent = frame })
	end
	edge(UDim2.new(1, 0, 0, 2), UDim2.fromScale(0, 0), a)
	edge(UDim2.new(0, 2, 1, 0), UDim2.fromScale(0, 0), a)
	edge(UDim2.new(1, 0, 0, 2), UDim2.new(0, 0, 1, -2), b)
	edge(UDim2.new(0, 2, 1, 0), UDim2.new(1, -2, 0, 0), b)
end

local function label(props: { [string]: any }): TextLabel
	local base: { [string]: any } = {
		BackgroundTransparency = 1,
		Font = Enum.Font.Arimo,
		TextSize = 14,
		TextColor3 = DARK,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}
	for key, value in props do
		base[key] = value
	end
	return make("TextLabel", base)
end

local function button(text: string, props: { [string]: any }): TextButton
	local base: { [string]: any } = {
		BackgroundColor3 = GREY,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Font = Enum.Font.Arimo,
		TextSize = 14,
		TextColor3 = DARK,
		Text = text,
	}
	for key, value in props do
		base[key] = value
	end
	local b = make("TextButton", base)
	bevel(b, true)
	return b
end

function Computer.IsOpen(): boolean
	return isOpen
end

function Computer.Close()
	if isOpen and root then
		isOpen = false
		root.Visible = false
	end
end

function Computer.Open()
	if root and not isOpen then
		isOpen = true
		root.Visible = true
		for _, hook in openHooks do
			hook()
		end
	end
end

function Computer.Init(deps: Deps)
	local Config, Format, Sfx = deps.Config, deps.Format, deps.Sfx

	local function attr(name: string, default: number): number
		return (player:GetAttribute(name) :: number?) or default
	end

	-- Dimmed backdrop. Modal frees the mouse; clicking outside the monitor walks away.
	local backdrop: TextButton = make("TextButton", {
		Name = "Computer",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Modal = true,
		Text = "",
		Visible = false,
		ZIndex = 50,
		Parent = deps.Gui,
	})
	root = backdrop
	backdrop.Activated:Connect(Computer.Close)

	local scale = make("UIScale", {})
	local monitor = make("TextButton", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(SCREEN_W + BEZEL * 2, SCREEN_H + BEZEL * 2 + 22),
		BackgroundColor3 = BEIGE,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		ZIndex = 50,
		Parent = backdrop,
	}, { make("UICorner", { CornerRadius = UDim.new(0, 18) }), scale })
	label({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -6),
		Size = UDim2.fromOffset(300, 16),
		Font = Enum.Font.ArimoBold,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(120, 112, 92),
		TextXAlignment = Enum.TextXAlignment.Center,
		Text = "RACKMASTER  486",
		ZIndex = 51,
		Parent = monitor,
	})
	make("Frame", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -30, 1, -9),
		Size = UDim2.fromOffset(10, 6),
		BackgroundColor3 = Color3.fromRGB(60, 230, 90),
		BorderSizePixel = 0,
		ZIndex = 51,
		Parent = monitor,
	})

	local function fit()
		local camera = Workspace.CurrentCamera
		local view = if camera then camera.ViewportSize else Vector2.new(1280, 720)
		scale.Scale = math.clamp(math.min((view.X - 24) / monitor.Size.X.Offset, (view.Y - 24) / monitor.Size.Y.Offset), 0.4, 1.25)
	end
	fit()
	if Workspace.CurrentCamera then
		Workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fit)
	end

	local screen = make("Frame", {
		Position = UDim2.fromOffset(BEZEL, BEZEL),
		Size = UDim2.fromOffset(SCREEN_W, SCREEN_H),
		BackgroundColor3 = TEAL,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 51,
		Parent = monitor,
	})

	-- ── Taskbar ──────────────────────────────────────────────────────────
	local taskbar = make("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, TASKBAR),
		BackgroundColor3 = GREY,
		BorderSizePixel = 0,
		ZIndex = 60,
		Parent = screen,
	})
	make("Frame", { Size = UDim2.new(1, 0, 0, 2), BackgroundColor3 = LIGHT, BorderSizePixel = 0, ZIndex = 61, Parent = taskbar })
	local startButton = button("Start", {
		Position = UDim2.fromOffset(4, 5),
		Size = UDim2.fromOffset(64, 23),
		Font = Enum.Font.ArimoBold,
		ZIndex = 61,
		Parent = taskbar,
	})
	local taskLabel = label({
		Position = UDim2.fromOffset(78, 5),
		Size = UDim2.fromOffset(170, 23),
		BackgroundTransparency = 0,
		BackgroundColor3 = GREY,
		Font = Enum.Font.ArimoBold,
		Text = "",
		Visible = false,
		ZIndex = 61,
		Parent = taskbar,
	})
	bevel(taskLabel, false)
	local tray = make("Frame", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -4, 0, 5),
		Size = UDim2.fromOffset(190, 23),
		BackgroundColor3 = GREY,
		BorderSizePixel = 0,
		ZIndex = 61,
		Parent = taskbar,
	})
	bevel(tray, false)
	local trayCash = label({ Position = UDim2.fromOffset(8, 0), Size = UDim2.new(1, -66, 1, 0), Font = Enum.Font.ArimoBold, ZIndex = 62, Parent = tray })
	local trayClock = label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 0),
		Size = UDim2.fromOffset(50, 23),
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 62,
		Parent = tray,
	})

	-- ── Windows ──────────────────────────────────────────────────────────
	type Window = { Frame: Frame, Title: string, Body: ScrollingFrame, Status: TextLabel, Refresh: () -> () }
	local windows: { [string]: Window } = {}
	local current: Window? = nil

	local function setStatus(text: string?, ok: boolean)
		local w = current
		if w and text then
			w.Status.Text = text
			w.Status.TextColor3 = if ok then OK_GREEN else BAD_RED
		end
	end

	local function show(id: string?)
		for key, w in windows do
			w.Frame.Visible = key == id
		end
		current = if id then windows[id] else nil
		taskLabel.Visible = current ~= nil
		if current then
			taskLabel.Text = "  " .. current.Title
			current.Status.TextColor3 = DARK
			current.Refresh()
		end
	end

	local function window(id: string, title: string, statusText: string): Window
		local frame = make("Frame", {
			Position = UDim2.fromOffset(112, 14),
			Size = UDim2.fromOffset(SCREEN_W - 126, SCREEN_H - TASKBAR - 28),
			BackgroundColor3 = GREY,
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 55,
			Parent = screen,
		})
		bevel(frame, true)
		local bar = make("Frame", {
			Position = UDim2.fromOffset(4, 4),
			Size = UDim2.new(1, -8, 0, 24),
			BackgroundColor3 = NAVY,
			BorderSizePixel = 0,
			ZIndex = 56,
			Parent = frame,
		}, { make("UIGradient", { Color = ColorSequence.new(NAVY, Color3.fromRGB(16, 132, 208)) }) })
		label({
			Position = UDim2.fromOffset(8, 0),
			Size = UDim2.new(1, -40, 1, 0),
			Font = Enum.Font.ArimoBold,
			TextColor3 = LIGHT,
			Text = title,
			ZIndex = 57,
			Parent = bar,
		})
		local close = button("X", {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -3, 0.5, 0),
			Size = UDim2.fromOffset(20, 18),
			Font = Enum.Font.ArimoBold,
			TextSize = 12,
			ZIndex = 57,
			Parent = bar,
		})
		close.Activated:Connect(function()
			Sfx.Play("Grab")
			show(nil)
		end)
		local well = make("Frame", {
			Position = UDim2.fromOffset(8, 34),
			Size = UDim2.new(1, -16, 1, -68),
			BackgroundColor3 = LIGHT,
			BorderSizePixel = 0,
			ZIndex = 56,
			Parent = frame,
		})
		bevel(well, false)
		local body = make("ScrollingFrame", {
			Position = UDim2.fromOffset(2, 2),
			Size = UDim2.new(1, -4, 1, -4),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollBarThickness = 12,
			ScrollBarImageColor3 = SHADE,
			ZIndex = 57,
			Parent = well,
		}, { make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }) })
		local statusBox = make("Frame", {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 8, 1, -8),
			Size = UDim2.new(1, -16, 0, 22),
			BackgroundColor3 = GREY,
			BorderSizePixel = 0,
			ZIndex = 56,
			Parent = frame,
		})
		bevel(statusBox, false)
		local status = label({ Position = UDim2.fromOffset(8, 0), Size = UDim2.new(1, -16, 1, 0), Text = statusText, ZIndex = 58, Parent = statusBox })
		local w: Window = { Frame = frame, Title = title, Body = body, Status = status, Refresh = function() end }
		windows[id] = w
		return w
	end

	local busy = false
	local function call(action: string, arg: string, sound: string)
		if busy then
			return
		end
		busy = true
		local ok, success, message = pcall(function()
			return deps.Action:InvokeServer(action, arg, "")
		end)
		busy = false
		if not ok then
			setStatus("Connection hiccup, try again", false)
			return
		end
		setStatus(message, success)
		Sfx.Play(if success then sound else "Error")
	end

	-- One line in a list: swatch, name, detail, price, and a button
	type Row = { Frame: Frame, Swatch: Frame, Name: TextLabel, Detail: TextLabel, Price: TextLabel, Button: TextButton }
	local function row(w: Window, order: number, color: Color3, buttonText: string): Row
		local frame = make("Frame", {
			LayoutOrder = order,
			Size = UDim2.new(1, -14, 0, 50),
			BackgroundColor3 = if order % 2 == 0 then Color3.fromRGB(240, 240, 240) else LIGHT,
			BorderSizePixel = 0,
			ZIndex = 57,
			Parent = w.Body,
		})
		local swatch = make("Frame", { Position = UDim2.fromOffset(10, 9), Size = UDim2.fromOffset(32, 32), BackgroundColor3 = color, BorderSizePixel = 0, ZIndex = 58, Parent = frame })
		bevel(swatch, false)
		local name = label({ Position = UDim2.fromOffset(54, 7), Size = UDim2.new(1, -260, 0, 18), Font = Enum.Font.ArimoBold, TextSize = 15, ZIndex = 58, Parent = frame })
		local detail = label({ Position = UDim2.fromOffset(54, 26), Size = UDim2.new(1, -260, 0, 16), TextSize = 13, TextColor3 = Color3.fromRGB(70, 70, 70), ZIndex = 58, Parent = frame })
		local price = label({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -104, 0.5, 0),
			Size = UDim2.fromOffset(92, 20),
			Font = Enum.Font.ArimoBold,
			TextSize = 15,
			TextXAlignment = Enum.TextXAlignment.Right,
			ZIndex = 58,
			Parent = frame,
		})
		local b = button(buttonText, {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.fromOffset(82, 28),
			ZIndex = 58,
			Parent = frame,
		})
		return { Frame = frame, Swatch = swatch, Name = name, Detail = detail, Price = price, Button = b }
	end

	local function priceRow(r: Row, cost: number)
		r.Price.Text = Format.Money(cost)
		r.Price.TextColor3 = if attr("Cash", 0) >= cost then OK_GREEN else BAD_RED
	end

	-- Parts Shop and Turrets: both order crates to the pallet
	local POWER_KINDS = { Wheel = true, Hamster = true }
	type Category = { Name: string, Kinds: { [string]: boolean }? } -- no Kinds: everything
	local function orderWindow(id: string, title: string, group: string, footer: string, categories: { Category }?)
		local wantTurrets = group == "Turret"
		local w = window(id, title, footer)
		local rows: { { Part: any, Row: Row, Detail: string } } = {}

		-- Optional tab strip over the list, to show one kind of part at a time
		local applyFilter: () -> () = function() end
		local cats = categories
		if cats then
			local TAB_H = 24
			local well = w.Body.Parent :: Frame
			well.Position = UDim2.fromOffset(8, 34 + TAB_H + 6)
			well.Size = UDim2.new(1, -16, 1, -68 - TAB_H - 6)
			local strip = make("Frame", {
				Position = UDim2.fromOffset(8, 34),
				Size = UDim2.new(1, -16, 0, TAB_H),
				BackgroundTransparency = 1,
				ZIndex = 56,
				Parent = w.Frame,
			}, { make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }) })
			local selected = 1
			local tabs: { TextButton } = {}
			applyFilter = function()
				local kinds = cats[selected].Kinds
				local shown = 0
				for _, item in rows do
					local visible = kinds == nil or kinds[item.Part.Kind] == true
					item.Row.Frame.Visible = visible
					if visible then
						shown += 1
						-- keep the zebra stripes even with rows hidden
						item.Row.Frame.BackgroundColor3 = if shown % 2 == 0 then Color3.fromRGB(240, 240, 240) else LIGHT
					end
				end
				for i, tab in tabs do
					local on = i == selected
					tab.BackgroundColor3 = if on then LIGHT else GREY
					tab.Font = if on then Enum.Font.ArimoBold else Enum.Font.Arimo
				end
				w.Body.CanvasPosition = Vector2.zero
			end
			for i, category in cats do
				local tab = button(category.Name, {
					LayoutOrder = i,
					Size = UDim2.fromOffset(92, TAB_H),
					ZIndex = 57,
					Parent = strip,
				})
				tab.Activated:Connect(function()
					if selected ~= i then
						selected = i
						Sfx.Play("Grab")
						applyFilter()
					end
				end)
				table.insert(tabs, tab)
			end
		end
		local n = 0
		local parts = table.clone(Config.Parts)
		if wantTurrets then
			table.sort(parts, function(a: any, b: any)
				if (a.Level or 0) ~= (b.Level or 0) then
					return (a.Level or 0) < (b.Level or 0)
				end
				return a.Cost < b.Cost
			end)
		end
		for _, part in parts do
			local partGroup = if part.Kind == "Turret" then "Turret" elseif POWER_KINDS[part.Kind] then "Power" else "Parts"
			if partGroup == group then
				n += 1
				local r = row(w, n, part.Color, "Order")
				local turret = if wantTurrets then Config.GetTurret(part.Id) else nil
				local detail = if turret
					then `{part.Spec}  ({Format.Number(turret.Damage)} dmg, {turret.FireRate}/s, range {turret.Range}, draws {Format.Watts(turret.Watts)})`
					elseif part.Kind == "Hamster" then `Generates {Format.Watts(part.Capacity or 0)} in a wheel`
					elseif part.Kind == "Gpu" then `+{Format.Money((Config.GetGpu(part.Id) :: any).Income)}/s, draws {Format.Watts(part.Watts or 0)}`
					elseif part.Kind == "Weapon" then (function(gun: any)
						local shape = if gun.Cone then ", cone" elseif gun.Splash > 0 then ", blast" else ""
						return `{part.Spec}  ({Format.Number(gun.Damage)} dmg, {gun.FireRate}/s, range {gun.Range}{shape})`
					end)(Config.GetWeapon(part.Id))
					else part.Spec
				r.Button.Activated:Connect(function()
					call("Order", part.Id, "Drop")
				end)
				table.insert(rows, { Part = part, Row = r, Detail = detail })
			end
		end
		applyFilter()
		w.Refresh = function()
			for _, item in rows do
				local cost = if item.Part.Kind == "Rack" then attr("RackCost", 0) elseif item.Part.Kind == "Wheel" then attr("WheelCost", 0) else item.Part.Cost
				local level = attr("MatrixLevel", 0)
				local locked = (item.Part.Level or 0) > level
				-- You only get to see what the very next level holds. The rest is a rumour.
				local hidden = (item.Part.Level or 0) > level + 1
				item.Row.Button.Visible = not locked
				item.Row.Name.TextColor3 = if locked then SHADE else DARK
				item.Row.Name.Text = if hidden then "???" else item.Part.Name
				item.Row.Detail.Text = if hidden then "The Matrix has not shown you this yet." else item.Detail
				item.Row.Swatch.BackgroundColor3 = if hidden then Color3.fromRGB(40, 40, 40) else item.Part.Color
				local ownedList = if item.Part.Kind == "Weapon" then "Weapons" elseif item.Part.Kind == "Robot" then "Robots" else nil
				local ownedGun = ownedList ~= nil and string.find("," .. tostring(player:GetAttribute(ownedList) or "") .. ",", "," .. item.Part.Id .. ",", 1, true) ~= nil
				if ownedGun then
					item.Row.Button.Visible = false
					item.Row.Price.Text = "OWNED"
					item.Row.Price.TextColor3 = SHADE
				elseif locked then
					item.Row.Price.Text = `Matrix Lv {item.Part.Level}`
					item.Row.Price.TextColor3 = SHADE
				else
					priceRow(item.Row, cost)
				end
			end
			local extra = if wantTurrets then `   Turrets placed: {attr("TurretCount", 0)}/{attr("TurretMax", Config.TurretPermits[1].Max)}` else ""
			if group == "Power" then
				local draw, supply = attr("PowerDraw", 0), attr("PowerSupply", 0)
				extra = `   Power: {Format.Watts(draw)} of {Format.Watts(supply)}{if draw > supply then "  SHORT" else ""}`
			end
			if w.Status.TextColor3 == DARK then
				w.Status.Text = `{footer}   Pallet: {attr("StockCount", 0)}/{attr("StockMax", Config.Pallets[1].Slots)} crates{extra}`
			end
		end
	end
	orderWindow("Shop", "Parts Shop", "Parts", "Orders land on the delivery pallet.", {
		{ Name = "All" },
		{ Name = "GPUs", Kinds = { Gpu = true } },
		{ Name = "PSUs", Kinds = { Psu = true } },
		{ Name = "Racks", Kinds = { Rack = true, Switch = true } },
		{ Name = "Weapons", Kinds = { Weapon = true } },
		{ Name = "Robots", Kinds = { Robot = true } },
	})
	orderWindow("Turrets", "Turret Depot", "Turret", "Carry the crate out, click the floor to set it down, then cable it to the breaker.")
	orderWindow("Hamsters", "Hamster Mart", "Power", "Wheel + hamster + cable = power.")

	-- The Matrix: pay in, level up, unlock the next tier of everything
	do
		local w = window("Matrix", "MATRIX.EXE", "It owns this place. It can be reasoned with, at a price.")
		local MATRIX_GREEN = Color3.fromRGB(0, 140, 60)
		local rows: { { Level: any, Row: Row } } = {}
		for i, level in Config.MatrixLevels do
			local r = row(w, i, Color3.fromRGB(8, 10, 9), "Invest")
			r.Frame.Size = UDim2.new(1, -14, 0, 58)
			r.Button.Activated:Connect(function()
				call("Invest", "", "Online")
			end)
			table.insert(rows, { Level = level, Row = r })
		end
		-- Past the last level: reboot reality for a prestige level, and what each one gives you
		local base = #Config.MatrixLevels
		local reboot = row(w, base + 1, Color3.fromRGB(8, 10, 9), "Reboot...")
		reboot.Frame.Size = UDim2.new(1, -14, 0, 58)
		local armedUntil = 0
		reboot.Button.Activated:Connect(function()
			if os.clock() < armedUntil then
				armedUntil = 0
				reboot.Button.Text = "Reboot..."
				call("Prestige", "REBOOT", "Victory")
				return
			end
			-- asks twice, like a reset: it wipes the layer
			armedUntil = os.clock() + 4
			reboot.Button.Text = "Really?"
			setStatus("Click again to reboot: racks, cash, upgrades and the Matrix start over. Skills and prestige stay.", false)
			Sfx.Play("Error")
			task.delay(4, function()
				if armedUntil ~= 0 and os.clock() >= armedUntil then
					armedUntil = 0
					reboot.Button.Text = "Reboot..."
				end
			end)
		end)
		local rewards: { { Info: any, Row: Row } } = {}
		for i, info in Config.Prestige do
			local r = row(w, base + 1 + i, info.Color, "")
			r.Button.Visible = false
			table.insert(rewards, { Info = info, Row = r })
		end
		w.Refresh = function()
			local reached, paid = attr("MatrixLevel", 0), attr("MatrixPaid", 0)
			local prestige = attr("Prestige", 0)
			local nextPrestige = Config.Prestige[prestige + 1]
			local own = player:GetAttribute("OnFloor") == player:GetAttribute("HomeFloor")
			reboot.Name.Text = if nextPrestige then `REBOOT REALITY   (prestige {prestige} of {#Config.Prestige})` else `PRESTIGE {prestige}: {string.upper(Config.Prestige[prestige].Name)}`
			reboot.Name.TextColor3 = if reached >= base then MATRIX_GREEN else SHADE
			reboot.Button.Visible = nextPrestige ~= nil and reached >= base and own
			if not nextPrestige then
				reboot.Detail.Text = "There is nothing above this."
				reboot.Price.Text = "MAX"
				reboot.Price.TextColor3 = MATRIX_GREEN
			elseif reached < base then
				reboot.Detail.Text = `Reach Matrix level {base} first. Then everything starts over, and you come back with something to show for it.`
				reboot.Price.Text = Format.Money(nextPrestige.Cost)
				reboot.Price.TextColor3 = SHADE
			else
				reboot.Detail.Text = `Wipes this layer (skills stay). You get: {nextPrestige.Reward}, and +{math.floor(Config.PrestigeRules.Income * 100)}% income for good.`
				priceRow(reboot, nextPrestige.Cost)
			end
			for _, item in rewards do
				local info, r = item.Info, item.Row
				if info.Level <= prestige then
					r.Name.Text = `Prestige {info.Level}: {info.Name}  -  {info.Reward}`
					r.Name.TextColor3 = MATRIX_GREEN
					r.Detail.Text = info.Text
					r.Price.Text = "YOURS"
					r.Price.TextColor3 = MATRIX_GREEN
				elseif info.Level == prestige + 1 then
					r.Name.Text = `Prestige {info.Level}: {info.Name}  -  {info.Reward}`
					r.Name.TextColor3 = DARK
					r.Detail.Text = info.Text
					r.Price.Text = Format.Money(info.Cost)
					r.Price.TextColor3 = DARK
				else
					r.Name.Text = `Prestige {info.Level}: ???`
					r.Name.TextColor3 = SHADE
					r.Detail.Text = "You would have to see it on someone."
					r.Price.Text = Format.Money(info.Cost)
					r.Price.TextColor3 = SHADE
				end
			end
			for _, item in rows do
				local level, r = item.Level, item.Row
				local unlocks = Config.MatrixUnlocks(level.Level)
				r.Button.Visible = level.Level == reached + 1
				if level.Level <= reached then
					r.Name.Text = `Level {level.Level}: {level.Name}`
					r.Name.TextColor3 = MATRIX_GREEN
					r.Detail.Text = `{level.Line}  Unlocked: {unlocks}`
					r.Price.Text = "PAID"
					r.Price.TextColor3 = MATRIX_GREEN
				elseif level.Level == reached + 1 then
					r.Name.Text = `Level {level.Level}: {level.Name}   ({Format.Money(paid)} of {Format.Money(level.Cost)} paid)`
					r.Name.TextColor3 = DARK
					r.Detail.Text = `Unlocks: {unlocks}`
					priceRow(r, math.min(math.ceil(level.Cost / 10), level.Cost - paid))
				else
					r.Name.Text = `Level {level.Level}: ???`
					r.Name.TextColor3 = SHADE
					r.Detail.Text = "The Matrix does not discuss this yet."
					r.Price.Text = Format.Money(level.Cost)
					r.Price.TextColor3 = SHADE
				end
			end
			if w.Status.TextColor3 == DARK then
				w.Status.Text = `Matrix level {reached} of {#Config.MatrixLevels}.  Each click sends a tenth of the price. You can also feed the obelisk by hand.`
			end
		end
	end

	-- Upgrades: armour, pack, pallet, turret permit and the network core (guns are in the Parts Shop)
	do
		local w = window("Upgrades", "Upgrades", "Upgrades apply the moment you buy them.")
		type Line = { List: { any }, Attribute: string, Action: string, Label: string, Stat: (any) -> string, Row: Row }
		local lines: { Line } = {}
		local function line(order: number, text: string, color: Color3, list: { any }, attribute: string, action: string, stat: (any) -> string)
			local r = row(w, order, color, "Buy")
			r.Frame.Size = UDim2.new(1, -14, 0, 58)
			r.Button.Activated:Connect(function()
				call(action, "", "Online")
			end)
			table.insert(lines, { List = list, Attribute = attribute, Action = action, Label = text, Stat = stat, Row = r })
		end
		line(2, "Armor", Color3.fromRGB(90, 150, 255), Config.Armor, "ArmorTier", "BuyArmor", function(x)
			return `{Format.Number(x.MaxHealth)} HP`
		end)
		line(3, "Carrying", Color3.fromRGB(196, 160, 110), Config.Packs, "PackTier", "BuyPack", function(x)
			return `carry {x.Slots} part{if x.Slots == 1 then "" else "s"}`
		end)
		line(4, "Pallet", Color3.fromRGB(170, 130, 80), Config.Pallets, "PalletTier", "BuyPallet", function(x)
			return `{x.Slots} crates`
		end)
		line(5, "Turret permit", Color3.fromRGB(255, 170, 60), Config.TurretPermits, "PermitTier", "BuyPermit", function(x)
			return `{x.Max} turrets`
		end)
		line(6, "Network core", Color3.fromRGB(40, 110, 230), Config.CoreTiers, "CoreTier", "BuyCore", function(x)
			return `{Format.Number(x.Capacity)} Gb`
		end)
		w.Refresh = function()
			for _, l in lines do
				local tier = attr(l.Attribute, 1)
				local cur, nxt = l.List[tier], l.List[tier + 1]
				l.Row.Name.Text = `{l.Label}: {cur.Name}  ({l.Stat(cur)})`
				if nxt and (nxt.Level or 0) > attr("MatrixLevel", 0) + 1 then
					l.Row.Detail.Text = "Next: ???"
					l.Row.Price.Text = `Matrix Lv {nxt.Level}`
					l.Row.Price.TextColor3 = SHADE
					l.Row.Button.Visible = false
				elseif nxt and (nxt.Level or 0) > attr("MatrixLevel", 0) then
					l.Row.Detail.Text = `Next: {nxt.Name}  ({l.Stat(nxt)})  -  the Matrix must allow it`
					l.Row.Price.Text = `Matrix Lv {nxt.Level}`
					l.Row.Price.TextColor3 = SHADE
					l.Row.Button.Visible = false
				elseif nxt then
					l.Row.Detail.Text = `Next: {nxt.Name}  ({l.Stat(nxt)})`
					priceRow(l.Row, nxt.Cost)
					l.Row.Button.Visible = true
				else
					l.Row.Detail.Text = "Fully upgraded"
					l.Row.Price.Text = "MAX"
					l.Row.Price.TextColor3 = SHADE
					l.Row.Button.Visible = false
				end
			end
			local load, capacity = attr("NetLoad", 0), attr("NetCapacity", 0)
			if w.Status.TextColor3 == DARK or load > capacity then
				local over = load > capacity
				w.Status.Text = `Network traffic: {Format.Number(load)} of {Format.Number(capacity)} Gb`
					.. (if over then "  -  OVERLOADED, GPUs are being throttled" else "")
				if over then
					w.Status.TextColor3 = BAD_RED
				end
			end
		end
	end

	-- System: save now, or wipe the layer and start over
	do
		local w = window("System", "System", "Progress also saves by itself every minute, and when you leave.")
		local save = row(w, 1, Color3.fromRGB(120, 170, 255), "Save")
		save.Name.Text = "Save progress"
		save.Detail.Text = "Writes your datacenter to disk right now."
		save.Price.Text = ""
		save.Button.Activated:Connect(function()
			call("Save", "", "Online")
		end)
		local reset = row(w, 2, BAD_RED, "Reset...")
		reset.Name.Text = "Reset progress"
		reset.Detail.Text = "Wipes racks, cash, upgrades and the Matrix. No undo."
		reset.Price.Text = ""
		local armedUntil = 0
		reset.Button.Activated:Connect(function()
			if os.clock() < armedUntil then
				armedUntil = 0
				reset.Button.Text = "Reset..."
				call("Reset", "RESET", "Explosion")
				return
			end
			-- asks twice: the second click has to come within a few seconds
			armedUntil = os.clock() + 4
			reset.Button.Text = "Really?"
			setStatus("Click again to erase EVERYTHING on your layer. This cannot be undone.", false)
			Sfx.Play("Error")
			task.delay(4, function()
				if armedUntil ~= 0 and os.clock() >= armedUntil then
					armedUntil = 0
					reset.Button.Text = "Reset..."
				end
			end)
		end)
		w.Refresh = function()
			local own = player:GetAttribute("OnFloor") == player:GetAttribute("HomeFloor")
			save.Button.Visible = own
			reset.Button.Visible = own
			if not own then
				save.Detail.Text = "This is a partner's layer. Only they can save it."
				reset.Detail.Text = "You can only reset your own layer."
			else
				save.Detail.Text = "Writes your datacenter to disk right now."
				reset.Detail.Text = "Wipes racks, cash, upgrades and the Matrix. No undo."
			end
		end
	end

	-- ── Desktop icons and Start menu ─────────────────────────────────────
	local programs = {
		{ Id = "Shop", Name = "Parts Shop", Glyph = "$", Color = Color3.fromRGB(255, 220, 90) },
		{ Id = "Upgrades", Name = "Upgrades", Glyph = "^", Color = Color3.fromRGB(120, 230, 140) },
		{ Id = "Turrets", Name = "Turret Depot", Glyph = "+", Color = Color3.fromRGB(255, 120, 120) },
		{ Id = "Hamsters", Name = "Hamster Mart", Glyph = "@", Color = Color3.fromRGB(255, 170, 80) },
		{ Id = "Matrix", Name = "MATRIX.EXE", Glyph = "M", Color = Color3.fromRGB(60, 255, 120) },
		{ Id = "System", Name = "System", Glyph = "S", Color = Color3.fromRGB(150, 190, 255) },
	}
	for i, program in programs do
		local icon = make("TextButton", {
			Position = UDim2.fromOffset(10, 14 + (i - 1) * 88),
			Size = UDim2.fromOffset(92, 78),
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Text = "",
			ZIndex = 52,
			Parent = screen,
		})
		local art = make("TextLabel", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 4),
			Size = UDim2.fromOffset(40, 40),
			BackgroundColor3 = program.Color,
			BorderSizePixel = 0,
			Font = Enum.Font.ArimoBold,
			TextSize = 28,
			TextColor3 = DARK,
			Text = program.Glyph,
			ZIndex = 53,
			Parent = icon,
		})
		bevel(art, true)
		label({
			Position = UDim2.fromOffset(0, 50),
			Size = UDim2.new(1, 0, 0, 18),
			TextColor3 = LIGHT,
			TextXAlignment = Enum.TextXAlignment.Center,
			Text = program.Name,
			ZIndex = 53,
			Parent = icon,
		})
		icon.Activated:Connect(function()
			Sfx.Play("Plug")
			show(program.Id)
		end)
	end

	local menu = make("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 2, 1, -TASKBAR),
		Size = UDim2.fromOffset(170, (#programs + 1) * 30 + 8),
		BackgroundColor3 = GREY,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 70,
		Parent = screen,
	})
	bevel(menu, true)
	local function menuItem(index: number, text: string, run: () -> ())
		local item = make("TextButton", {
			Position = UDim2.fromOffset(4, 4 + (index - 1) * 30),
			Size = UDim2.new(1, -8, 0, 30),
			BackgroundColor3 = GREY,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Font = Enum.Font.Arimo,
			TextSize = 14,
			TextColor3 = DARK,
			TextXAlignment = Enum.TextXAlignment.Left,
			Text = "    " .. text,
			ZIndex = 72,
			Parent = menu,
		})
		item.MouseEnter:Connect(function()
			item.BackgroundColor3 = NAVY
			item.TextColor3 = LIGHT
		end)
		item.MouseLeave:Connect(function()
			item.BackgroundColor3 = GREY
			item.TextColor3 = DARK
		end)
		item.Activated:Connect(function()
			menu.Visible = false
			Sfx.Play("Plug")
			run()
		end)
	end
	for i, program in programs do
		menuItem(i, program.Name, function()
			show(program.Id)
		end)
	end
	menuItem(#programs + 1, "Shut Down...", Computer.Close)
	startButton.Activated:Connect(function()
		Sfx.Play("Grab")
		menu.Visible = not menu.Visible
	end)

	-- ── Keeping it current ───────────────────────────────────────────────
	local function refresh()
		if not isOpen then
			return
		end
		trayCash.Text = Format.Money(attr("Cash", 0))
		local w = current
		if w then
			w.Refresh()
		end
	end
	for _, name in { "Cash", "RackCost", "StockCount", "TurretCount", "Weapons", "Robots", "ArmorTier", "PackTier", "PalletTier", "PermitTier", "StockMax", "TurretMax", "CoreTier", "NetLoad", "NetCapacity", "MatrixLevel", "MatrixPaid", "PowerDraw", "PowerSupply", "WheelCost" } do
		player:GetAttributeChangedSignal(name):Connect(refresh)
	end
	table.insert(openHooks, function()
		menu.Visible = false
		if not current then
			show("Shop")
		end
		local w = current
		if w then
			w.Status.TextColor3 = DARK
		end
		refresh()
	end)

	local lastCheck = 0
	RunService.Heartbeat:Connect(function()
		if not isOpen then
			return
		end
		local now = os.clock()
		if now - lastCheck < 0.25 then
			return
		end
		lastCheck = now
		trayClock.Text = os.date("%H:%M")
		-- Walk away (or get dragged off by a gnome fight) and the screen goes with you
		local origin = player:GetAttribute("PlotOrigin") :: Vector3?
		local character = player.Character
		local hrp = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not origin or not hrp or not humanoid or humanoid.Health <= 0 then
			Computer.Close()
			return
		end
		local desk = Config.Build.Desk
		local away = hrp.Position - (origin + Vector3.new(desk.X, 0, desk.Z + 2))
		if Vector3.new(away.X, 0, away.Z).Magnitude > Config.Build.DeskReach then
			Computer.Close()
		end
	end)
end

return Computer
