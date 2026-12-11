--!strict
-- Robots: slow helpers that live on a layer once bought. Each has one job
-- (Config.Robots): the Fixer repairs turrets, the Swapper fits better parts
-- from the pallet, the Builder sets down and assembles rack kits. They roll
-- along the aisles between the racks and wait on a dock beside the pallet.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local DataService = require(script.Parent.DataService)
local PlotService = require(script.Parent.PlotService)
local TurretService = require(script.Parent.TurretService)

local R = Config.RobotRules
local W = Config.Warehouse
local GROUND_Y = 1
local FRONT_Z = -10 -- plot-local: behind this line a robot keeps to the aisles
local GATE_Z = -3 -- where it leaves the open floor, between the core and its neighbours
local GATE_X = 6
local PALLET_STAND = Vector3.new(Config.Build.Depot.X, 0, 0)

export type Ctx = {
	Plot: PlotService.Plot,
	Data: DataService.PlayerData,
	Defense: TurretService.Defense,
	Awake: () -> boolean, -- is anyone on the layer?
	RackChanged: (slot: string) -> (), -- redraw the rack and refresh the money
	StockChanged: () -> (), -- redraw the pallet
}

type Bot = {
	Type: Config.Robot,
	Model: Model,
	Root: BasePart,
	Label: TextLabel,
	Box: BasePart, -- the crate on its back, hidden while empty
	Sparks: ParticleEmitter,
	At: Vector3, -- plot-local, on the floor
	Carrying: string?, -- part id of the crate on its back
}

export type Crew = {
	Ctx: Ctx,
	Folder: Folder,
	Bots: { [string]: Bot },
	Running: boolean,
	Speed: number, -- crew skill: how much faster than normal they roll and work
}

local RobotService = {}

-- ── Model ────────────────────────────────────────────────────────────────

local DARK = Color3.fromRGB(40, 42, 48)
local STEEL = Color3.fromRGB(150, 155, 165)

local function piece(model: Model, root: BasePart, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Size = size
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	if shape then
		p.Shape = shape
	end
	p.Anchored = false
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CFrame = root.CFrame * offset
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = root
	weld.Part1 = p
	weld.Parent = p
	p.Parent = model
	return p
end

-- Built facing -Z, standing on its root (a hidden plate on the floor)
local function buildModel(robot: Config.Robot, at: CFrame): (Model, BasePart, TextLabel, BasePart, ParticleEmitter)
	local model = Instance.new("Model")
	model.Name = robot.Id
	local root = Instance.new("Part")
	root.Name = "Root"
	root.Size = Vector3.new(2.4, 0.2, 3)
	root.Transparency = 1
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.CFrame = at
	root.Parent = model
	model.PrimaryPart = root

	local color = robot.Color
	-- tracks
	for _, side in { -1, 1 } do
		piece(model, root, Vector3.new(0.6, 0.8, 3), CFrame.new(side * 0.95, 0.4, 0), DARK, Enum.Material.Metal)
		piece(model, root, Vector3.new(0.7, 0.25, 2.2), CFrame.new(side * 0.95, 0.85, 0), STEEL, Enum.Material.Metal)
	end
	-- body and the cargo deck behind the head
	piece(model, root, Vector3.new(1.5, 1.2, 2.6), CFrame.new(0, 1.3, 0), color, Enum.Material.Metal)
	piece(model, root, Vector3.new(1.6, 0.15, 2.7), CFrame.new(0, 1.95, 0), DARK, Enum.Material.Metal)
	piece(model, root, Vector3.new(1.3, 0.25, 0.1), CFrame.new(0, 1.3, -1.32), DARK)
	-- head
	piece(model, root, Vector3.new(0.4, 0.4, 0.4), CFrame.new(0, 2.2, -0.75), STEEL, Enum.Material.Metal)
	local head = piece(model, root, Vector3.new(1.2, 0.8, 1), CFrame.new(0, 2.75, -0.75), DARK, Enum.Material.Metal)
	head.Name = "Head"
	piece(model, root, Vector3.new(0.9, 0.22, 0.08), CFrame.new(0, 2.8, -1.28), color, Enum.Material.Neon)
	piece(model, root, Vector3.new(0.08, 0.7, 0.08), CFrame.new(0.4, 3.5, -0.5), STEEL, Enum.Material.Metal)
	piece(model, root, Vector3.new(0.25, 0.25, 0.25), CFrame.new(0.4, 3.9, -0.5), color, Enum.Material.Neon, Enum.PartType.Ball)

	-- the tool says what it is for
	local tip: BasePart
	if robot.Job == "Repair" then
		-- one arm with a welding torch
		piece(model, root, Vector3.new(0.3, 0.3, 1.5), CFrame.new(0.95, 1.6, -1.5), STEEL, Enum.Material.Metal)
		piece(model, root, Vector3.new(0.45, 0.45, 0.5), CFrame.new(0.95, 1.6, -2.3), DARK, Enum.Material.Metal)
		tip = piece(model, root, Vector3.new(0.2, 0.2, 0.3), CFrame.new(0.95, 1.6, -2.65), Color3.fromRGB(255, 230, 150), Enum.Material.Neon)
	elseif robot.Job == "Upgrade" then
		-- forklift tines
		for _, side in { -1, 1 } do
			piece(model, root, Vector3.new(0.2, 0.15, 1.6), CFrame.new(side * 0.4, 1.0, -2.0), STEEL, Enum.Material.Metal)
		end
		piece(model, root, Vector3.new(1.2, 1.3, 0.15), CFrame.new(0, 1.5, -1.4), DARK, Enum.Material.Metal)
		tip = piece(model, root, Vector3.new(0.9, 0.1, 0.1), CFrame.new(0, 1.0, -2.8), color, Enum.Material.Neon)
	else
		-- a crane arm over the head with a hook
		piece(model, root, Vector3.new(0.3, 2.2, 0.3), CFrame.new(-0.5, 3.0, 0.9), STEEL, Enum.Material.Metal)
		piece(model, root, Vector3.new(0.3, 0.3, 3.4), CFrame.new(-0.5, 4.1, -0.6), color, Enum.Material.Metal)
		piece(model, root, Vector3.new(0.06, 1.2, 0.06), CFrame.new(-0.5, 3.5, -2.2), DARK)
		tip = piece(model, root, Vector3.new(0.3, 0.3, 0.3), CFrame.new(-0.5, 2.85, -2.2), Color3.fromRGB(255, 230, 150), Enum.Material.Neon, Enum.PartType.Ball)
	end
	local sparks = Instance.new("ParticleEmitter")
	sparks.Enabled = false
	sparks.Rate = 40
	sparks.Lifetime = NumberRange.new(0.2, 0.45)
	sparks.Speed = NumberRange.new(4, 9)
	sparks.SpreadAngle = Vector2.new(180, 180)
	sparks.Acceleration = Vector3.new(0, -30, 0)
	sparks.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.18), NumberSequenceKeypoint.new(1, 0) })
	sparks.Color = ColorSequence.new(Color3.fromRGB(255, 230, 140), Color3.fromRGB(255, 120, 30))
	sparks.LightEmission = 1
	sparks.Parent = tip

	local box = piece(model, root, Vector3.new(1.2, 1.1, 1.2), CFrame.new(0, 2.58, 0.6), color)
	box.Name = "Cargo"
	box.Transparency = 1

	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(220, 40)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 2.2, 0)
	gui.MaxDistance = 90
	gui.AlwaysOnTop = false
	gui.Adornee = head
	gui.Parent = head
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextSize = 14
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeTransparency = 0.4
	label.Text = robot.Name
	label.Parent = gui
	return model, root, label, box, sparks
end

local function buildDock(crew: Crew, robot: Config.Robot)
	local origin = crew.Ctx.Plot.Origin
	local pad = Instance.new("Part")
	pad.Name = "Dock_" .. robot.Id
	pad.Anchored = true
	pad.CanCollide = false
	pad.CanQuery = false
	pad.Size = Vector3.new(3, 0.1, 3.6)
	pad.Color = DARK
	pad.Material = Enum.Material.Metal
	pad.CFrame = origin * CFrame.new(robot.Dock.X, GROUND_Y + 0.05, robot.Dock.Z)
	pad.Parent = crew.Folder
	for _, side in { -1, 1 } do
		local strip = Instance.new("Part")
		strip.Anchored = true
		strip.CanCollide = false
		strip.CanQuery = false
		strip.Size = Vector3.new(0.15, 0.12, 3.6)
		strip.Color = robot.Color
		strip.Material = Enum.Material.Neon
		strip.CFrame = pad.CFrame * CFrame.new(side * 1.4, 0.02, 0)
		strip.Parent = pad
	end
end

-- ── Getting around ───────────────────────────────────────────────────────

local function flat(x: number, z: number): Vector3
	return Vector3.new(x, 0, z)
end

-- The aisle in front of a rack row, where a robot stands to work on it
local function laneZ(row: number): number
	return W.FirstRowZ + 6 - (row - 1) * W.SpacingZ
end

local function lanePoint(p: Vector3): Vector3
	local row = math.max(math.round((W.FirstRowZ + 6 - p.Z) / W.SpacingZ) + 1, 1)
	local half = (W.Columns / 2) * W.SpacingX + 12
	return flat(math.clamp(p.X, -half, half), laneZ(row))
end

-- The gap between two rack columns nearest to x
local function columnLane(x: number): number
	local half = (W.Columns / 2) * W.SpacingX
	return math.clamp(math.round(x / W.SpacingX) * W.SpacingX, -half, half)
end

-- Straight lines on the open floor; along the aisles once among the racks
local function route(a: Vector3, b: Vector3): { Vector3 }
	local points: { Vector3 } = {}
	local last = a
	local function add(p: Vector3)
		if (p - last).Magnitude > 0.05 then
			table.insert(points, p)
			last = p
		end
	end
	local aDeep, bDeep = a.Z < FRONT_Z, b.Z < FRONT_Z
	if not aDeep and not bDeep then
		add(b)
		return points
	end
	if aDeep then
		add(lanePoint(a))
	else
		local gate = if a.X < 0 then -GATE_X else GATE_X
		add(flat(gate, GATE_Z))
		add(flat(gate, laneZ(1)))
	end
	local goal = if bDeep then lanePoint(b) else flat(if b.X < 0 then -GATE_X else GATE_X, laneZ(1))
	if math.abs(goal.Z - last.Z) > 0.5 then
		local x = columnLane(last.X)
		add(flat(x, last.Z))
		add(flat(x, goal.Z))
	end
	add(goal)
	if not bDeep then
		add(flat(goal.X, GATE_Z))
	end
	add(b)
	return points
end

local function world(crew: Crew, p: Vector3): Vector3
	return crew.Ctx.Plot.Origin:PointToWorldSpace(Vector3.new(p.X, GROUND_Y, p.Z))
end

local function alive(crew: Crew, bot: Bot): boolean
	return crew.Running and bot.Model.Parent ~= nil
end

local function say(bot: Bot, status: string)
	bot.Label.Text = `{bot.Type.Name}\n{status}`
end

local function face(crew: Crew, bot: Bot, toward: Vector3)
	local from, to = world(crew, bot.At), world(crew, toward)
	if (to - from).Magnitude < 0.1 then
		return
	end
	TweenService:Create(bot.Root, TweenInfo.new(0.25), { CFrame = CFrame.lookAt(from, to) }):Play()
	task.wait(0.25)
end

-- Rolls there along the aisles. False if the layer closed on the way.
local function go(crew: Crew, bot: Bot, target: Vector3): boolean
	for _, point in route(bot.At, target) do
		if not alive(crew, bot) then
			return false
		end
		face(crew, bot, point)
		local from, to = world(crew, bot.At), world(crew, point)
		local seconds = (to - from).Magnitude / (R.Speed * crew.Speed)
		TweenService:Create(bot.Root, TweenInfo.new(seconds, Enum.EasingStyle.Linear), { CFrame = CFrame.lookAt(from, to).Rotation + to }):Play()
		task.wait(seconds)
		bot.At = point
	end
	return alive(crew, bot)
end

local function work(crew: Crew, bot: Bot, seconds: number): boolean
	bot.Sparks.Enabled = true
	task.wait(seconds / crew.Speed)
	if bot.Model.Parent then
		bot.Sparks.Enabled = false
	end
	return alive(crew, bot)
end

local function setCargo(bot: Bot, partId: string?)
	bot.Carrying = partId
	local part = if partId then Config.GetPart(partId) else nil
	bot.Box.Transparency = if part then 0 else 1
	if part then
		bot.Box.Color = part.Color
	end
end

-- Goes to the pallet and takes that crate. False if it was gone by then.
local function fetch(crew: Crew, bot: Bot, partId: string): boolean
	local part = Config.GetPart(partId) :: Config.Part
	say(bot, `Fetching {part.Name}`)
	if not go(crew, bot, PALLET_STAND) then
		return false
	end
	face(crew, bot, flat(Config.Build.Depot.X, Config.Build.Depot.Z))
	local stock = crew.Ctx.Data.Stock
	local index = table.find(stock, partId)
	if not index then
		return false
	end
	table.remove(stock, index)
	setCargo(bot, partId)
	crew.Ctx.StockChanged()
	return true
end

-- The job fell through: the crate goes back where it came from
local function putBack(crew: Crew, bot: Bot)
	local partId = bot.Carrying
	if not partId then
		return
	end
	say(bot, "Taking it back")
	if go(crew, bot, PALLET_STAND) then
		table.insert(crew.Ctx.Data.Stock, partId)
		setCargo(bot, nil)
		crew.Ctx.StockChanged()
	end
end

local function rackStand(slot: string): Vector3
	local x, z = Config.SlotPosition(tonumber(slot) :: number)
	return flat(x, z + 6)
end

local function rackSpot(slot: string): Vector3
	local x, z = Config.SlotPosition(tonumber(slot) :: number)
	return flat(x, z)
end

-- ── Fixer: turrets ───────────────────────────────────────────────────────

local function worstTurret(crew: Crew): TurretService.Turret?
	local best: TurretService.Turret?, bestShare = nil, 1
	for _, t in crew.Ctx.Defense.Turrets do
		local share = t.Health / t.MaxHealth
		if share < bestShare then
			best, bestShare = t, share
		end
	end
	return best
end

local function anyOffline(crew: Crew): boolean
	for _, t in crew.Ctx.Defense.Turrets do
		if t.Disabled then
			return true
		end
	end
	return false
end

local function repairJob(crew: Crew, bot: Bot): boolean
	local turret = worstTurret(crew)
	if not turret then
		return false
	end
	local id = turret.Id
	local local3 = crew.Ctx.Plot.Origin:PointToObjectSpace(turret.Position)
	local spot = flat(local3.X, local3.Z)
	-- stop short of it: from its aisle if it is among the racks, else from wherever the robot is coming
	local from = if spot.Z < FRONT_Z then lanePoint(spot) else bot.At
	local gap = (from - spot).Magnitude
	local stand = if gap <= R.RepairReach then from else spot + (from - spot).Unit * (R.RepairReach - 1)
	say(bot, `Off to fix the {turret.Type.Name}`)
	if not go(crew, bot, stand) then
		return true
	end
	face(crew, bot, spot)
	while alive(crew, bot) do
		local t = crew.Ctx.Defense.Turrets[id]
		if not t or t.Health >= t.MaxHealth then
			break
		end
		if not t.Disabled and anyOffline(crew) then
			break -- this one fires again: get the dead ones going before topping it up
		end
		say(bot, `Repairing {t.Type.Name}`)
		bot.Sparks.Enabled = true
		TurretService.Repair(crew.Ctx.Defense, t, t.MaxHealth * R.RepairShare * 0.5 * crew.Speed)
		task.wait(0.5)
	end
	if bot.Model.Parent then
		bot.Sparks.Enabled = false
	end
	return true
end

-- ── Swapper: better parts ────────────────────────────────────────────────

type Swap = { PartId: string, Slot: string, Bay: string }

local function capacityOf(rack: Config.Rack): number
	local psu = rack.Bays.Psu
	local part = if psu then Config.GetPart(psu.Id) else nil
	return if part and part.Capacity then part.Capacity else 0
end

-- The bay this crate should replace: the weakest part of its kind that it
-- beats. A GPU only goes where the rack's PSU can still feed it.
local function swapTarget(crew: Crew, partId: string): Swap?
	local part = Config.GetPart(partId)
	if not part or (part.Kind ~= "Psu" and part.Kind ~= "Gpu") then
		return nil
	end
	local gpu = Config.GetGpu(partId)
	local best: Swap?, bestScore, bestSlot = nil, math.huge, math.huge
	for slot, rack in crew.Ctx.Data.Racks do
		if not rack.Built then
			continue
		end
		local n = tonumber(slot) or 0
		local status = Config.RackStatus(rack)
		for _, bay in Config.Bays do
			local state = rack.Bays[bay.Id]
			if bay.Kind ~= part.Kind or not state or not state.Seated then
				continue
			end
			local score: number?
			if part.Kind == "Psu" then
				local capacity = capacityOf(rack)
				if capacity < (part.Capacity or 0) then
					-- the fullest PSU first: that rack is the one that can't take a better GPU
					score = -status.Watts / math.max(capacity, 1)
				end
			elseif gpu then
				local old = Config.GetGpu(state.Id)
				if old and old.Income < gpu.Income and status.Watts - old.Watts + gpu.Watts <= status.Capacity then
					score = old.Income
				end
			end
			if score and (score < bestScore or (score == bestScore and n < bestSlot)) then
				best, bestScore, bestSlot = { PartId = partId, Slot = slot, Bay = bay.Id }, score, n
			end
		end
	end
	return best
end

local function partRank(partId: string): number
	local part = Config.GetPart(partId) :: Config.Part
	-- PSUs go in before the GPUs they make room for; then the best of each first
	return (if part.Kind == "Psu" then 1e18 else 0) + part.Cost
end

local function findSwap(crew: Crew): Swap?
	local best: Swap?, bestRank = nil, -1
	local seen: { [string]: boolean } = {}
	for _, partId in crew.Ctx.Data.Stock do
		if not seen[partId] then
			seen[partId] = true
			local swap = swapTarget(crew, partId)
			if swap and partRank(partId) > bestRank then
				best, bestRank = swap, partRank(partId)
			end
		end
	end
	return best
end

local function sameSwap(a: Swap?, b: Swap): boolean
	return a ~= nil and a.Slot == b.Slot and a.Bay == b.Bay
end

local function upgradeJob(crew: Crew, bot: Bot): boolean
	local swap = findSwap(crew)
	if not swap then
		return false
	end
	if not fetch(crew, bot, swap.PartId) then
		return true
	end
	local part = Config.GetPart(swap.PartId) :: Config.Part
	while alive(crew, bot) do
		-- things move while it rolls: aim for whatever is the right bay now
		local now = swapTarget(crew, swap.PartId)
		if not now then
			putBack(crew, bot)
			return true
		end
		swap = now
		say(bot, `Taking {part.Name} to rack {swap.Slot}`)
		if not go(crew, bot, rackStand(swap.Slot)) then
			return true
		end
		if not sameSwap(swapTarget(crew, swap.PartId), swap) then
			continue
		end
		face(crew, bot, rackSpot(swap.Slot))
		say(bot, `Swapping in {part.Name}`)
		if not work(crew, bot, R.SwapTime) then
			return true
		end
		if not sameSwap(swapTarget(crew, swap.PartId), swap) then
			continue
		end
		local state = crew.Ctx.Data.Racks[swap.Slot].Bays[swap.Bay]
		local old = Config.GetPart(state.Id) :: Config.Part
		state.Id = swap.PartId
		setCargo(bot, nil)
		crew.Ctx.Data.Cash += math.floor(old.Cost * R.Refund)
		crew.Ctx.RackChanged(swap.Slot)
		return true
	end
	return true
end

-- ── Builder: racks ───────────────────────────────────────────────────────

local function assemble(crew: Crew, bot: Bot, slot: string)
	if not go(crew, bot, rackStand(slot)) then
		return
	end
	face(crew, bot, rackSpot(slot))
	while alive(crew, bot) do
		local rack = crew.Ctx.Data.Racks[slot]
		if not rack or rack.Built then
			return
		end
		say(bot, `Assembling rack {slot}  ({rack.Progress}/{Config.Build.AssembleSteps})`)
		if not work(crew, bot, R.AssembleStepTime) then
			return
		end
		rack = crew.Ctx.Data.Racks[slot]
		if not rack or rack.Built then
			return
		end
		rack.Progress += 1
		if rack.Progress >= Config.Build.AssembleSteps then
			rack.Built = true
			rack.Progress = 0
		end
		crew.Ctx.RackChanged(slot)
	end
end

local function unbuiltRack(crew: Crew): string?
	local best: string?, bestSlot = nil, math.huge
	for slot, rack in crew.Ctx.Data.Racks do
		local n = tonumber(slot) or math.huge
		if not rack.Built and n < bestSlot then
			best, bestSlot = slot, n
		end
	end
	return best
end

local function freePad(crew: Crew): string?
	local racks = crew.Ctx.Data.Racks
	for i = 1, Config.PadCount(racks) do
		local slot = tostring(i)
		if not racks[slot] and crew.Ctx.Plot.Pads[slot] then
			return slot
		end
	end
	return nil
end

local function kitInStock(crew: Crew): string?
	for _, partId in crew.Ctx.Data.Stock do
		local part = Config.GetPart(partId)
		if part and part.Kind == "Rack" then
			return partId
		end
	end
	return nil
end

-- The empty bay this crate should go in: the first rack with room for it.
-- A GPU needs a PSU already there that can feed it.
local function fillTarget(crew: Crew, partId: string): Swap?
	local part = Config.GetPart(partId)
	if not part or (part.Kind ~= "Psu" and part.Kind ~= "Switch" and part.Kind ~= "Gpu") then
		return nil
	end
	local gpu = Config.GetGpu(partId)
	local best: Swap?, bestSlot = nil, math.huge
	for slot, rack in crew.Ctx.Data.Racks do
		local n = tonumber(slot) or math.huge
		if not rack.Built or n >= bestSlot then
			continue
		end
		local status = Config.RackStatus(rack)
		if gpu and (not rack.Bays.Psu or status.Watts + gpu.Watts > status.Capacity) then
			continue
		end
		for _, bay in Config.Bays do
			if bay.Kind == part.Kind and not rack.Bays[bay.Id] then
				best, bestSlot = { PartId = partId, Slot = slot, Bay = bay.Id }, n
				break
			end
		end
	end
	return best
end

local function findFill(crew: Crew): Swap?
	local best: Swap?, bestRank = nil, -1
	local seen: { [string]: boolean } = {}
	for _, partId in crew.Ctx.Data.Stock do
		if not seen[partId] then
			seen[partId] = true
			local part = Config.GetPart(partId)
			local fill = fillTarget(crew, partId)
			-- PSUs and switches before the GPUs that need them; then the best first
			local rank = if part then (if part.Kind == "Gpu" then 0 else 1e18) + part.Cost else 0
			if fill and rank > bestRank then
				best, bestRank = fill, rank
			end
		end
	end
	return best
end

-- Fits a part from the pallet into an empty bay, pushed all the way in. A GPU
-- gets its patch cable too if the rack has a switch with a free port.
local function fillJob(crew: Crew, bot: Bot): boolean
	local fill = findFill(crew)
	if not fill then
		return false
	end
	if not fetch(crew, bot, fill.PartId) then
		return true
	end
	local part = Config.GetPart(fill.PartId) :: Config.Part
	while alive(crew, bot) do
		local now = fillTarget(crew, fill.PartId)
		if not now then
			putBack(crew, bot)
			return true
		end
		fill = now
		say(bot, `Taking {part.Name} to rack {fill.Slot}`)
		if not go(crew, bot, rackStand(fill.Slot)) then
			return true
		end
		if not sameSwap(fillTarget(crew, fill.PartId), fill) then
			continue
		end
		face(crew, bot, rackSpot(fill.Slot))
		say(bot, `Fitting {part.Name}`)
		if not work(crew, bot, R.FitTime) then
			return true
		end
		if not sameSwap(fillTarget(crew, fill.PartId), fill) then
			continue
		end
		local data = crew.Ctx.Data
		local rack = data.Racks[fill.Slot]
		rack.Bays[fill.Bay] = { Id = fill.PartId, Seated = true }
		if part.Kind == "Gpu" and rack.Bays.Switch and data.Cash >= Config.Build.PatchCost then
			local used: { [number]: boolean } = {}
			for _, port in rack.Patch do
				used[port] = true
			end
			for port = 1, Config.Rack.GpuSlots do
				if not used[port] then
					rack.Patch[fill.Bay] = port
					data.Cash -= Config.Build.PatchCost
					break
				end
			end
		end
		setCargo(bot, nil)
		crew.Ctx.RackChanged(fill.Slot)
		return true
	end
	return true
end

local function buildJob(crew: Crew, bot: Bot): boolean
	local unbuilt = unbuiltRack(crew)
	if unbuilt then
		assemble(crew, bot, unbuilt)
		return true
	end
	local kit = kitInStock(crew)
	if not kit or not freePad(crew) then
		return fillJob(crew, bot)
	end
	if not fetch(crew, bot, kit) then
		return true
	end
	while alive(crew, bot) do
		local slot = freePad(crew)
		if not slot then
			putBack(crew, bot)
			return true
		end
		say(bot, `Taking a Rack Kit to spot {slot}`)
		if not go(crew, bot, rackStand(slot)) then
			return true
		end
		face(crew, bot, rackSpot(slot))
		say(bot, "Setting the kit down")
		if not work(crew, bot, R.KitTime) then
			return true
		end
		local racks = crew.Ctx.Data.Racks
		if racks[slot] then
			continue -- someone got there first
		end
		racks[slot] = Config.NewRack()
		setCargo(bot, nil)
		crew.Ctx.RackChanged(slot)
		PlotService.RefreshPads(crew.Ctx.Plot, racks)
		assemble(crew, bot, slot)
		return true
	end
	return true
end

-- ── Running them ─────────────────────────────────────────────────────────

local JOBS: { [string]: (Crew, Bot) -> boolean } = {
	Repair = repairJob,
	Upgrade = upgradeJob,
	Build = buildJob,
}

local function run(crew: Crew, bot: Bot)
	local job = JOBS[bot.Type.Job]
	while alive(crew, bot) do
		if not crew.Ctx.Awake() then
			task.wait(R.ThinkEvery)
			continue
		end
		local busy = job(crew, bot)
		if not alive(crew, bot) then
			return
		end
		if not busy then
			if (bot.At - bot.Type.Dock).Magnitude > 0.1 then
				say(bot, "Heading back")
				-- look for work again at every corner of the way home
				local corner = route(bot.At, bot.Type.Dock)[1]
				if go(crew, bot, corner) and (bot.At - bot.Type.Dock).Magnitude <= 0.1 then
					face(crew, bot, bot.Type.Dock + Vector3.new(0, 0, -5))
				end
			else
				say(bot, "Idle")
				task.wait(R.ThinkEvery)
			end
		end
	end
end

-- fresh: just unpacked, so it starts at the pallet and rolls to its dock
function RobotService.Add(crew: Crew, id: string, fresh: boolean?)
	local robot = Config.GetRobot(id)
	if not robot or crew.Bots[id] or not crew.Running then
		return
	end
	buildDock(crew, robot)
	local at = if fresh then PALLET_STAND else robot.Dock
	local model, root, label, box, sparks = buildModel(robot, CFrame.new(world(crew, at)))
	model.Parent = crew.Folder
	local bot: Bot = { Type = robot, Model = model, Root = root, Label = label, Box = box, Sparks = sparks, At = at }
	crew.Bots[id] = bot
	say(bot, "Idle")
	task.spawn(run, crew, bot)
end

function RobotService.New(ctx: Ctx): Crew
	local folder = Instance.new("Folder")
	folder.Name = "Robots"
	folder.Parent = ctx.Plot.Model
	local crew: Crew = { Ctx = ctx, Folder = folder, Bots = {}, Running = true, Speed = 1 }
	for _, id in ctx.Data.Robots do
		RobotService.Add(crew, id)
	end
	return crew
end

-- A crate a robot was carrying goes back on the pallet so it is saved
function RobotService.Stop(crew: Crew)
	if not crew.Running then
		return
	end
	crew.Running = false
	for _, bot in crew.Bots do
		if bot.Carrying then
			table.insert(crew.Ctx.Data.Stock, bot.Carrying)
			bot.Carrying = nil
		end
	end
	crew.Folder:Destroy()
end

return RobotService
