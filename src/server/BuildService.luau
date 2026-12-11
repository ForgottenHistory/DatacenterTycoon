--!strict
-- Hands-on server building: ordering parts to the pallet, carrying them,
-- slotting them into bays, hold-to-push / pull / assemble, and running cables.
-- Everything here is validated on the server; the client only asks.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Format)
local DataService = require(script.Parent.DataService)
local PlotService = require(script.Parent.PlotService)
local TurretService = require(script.Parent.TurretService)

local B = Config.Build

export type Cable = { Kind: string, Where: string, Port: string, Role: string }
type Hold = { Action: string, Slot: string, Bay: string, Key: string, Token: number, SlideStart: number?, SlideDuration: number?, SlideTo: number? }

export type Hooks = {
	Changed: () -> (), -- money/attributes need refreshing
	Notify: (message: string, kind: string) -> (),
	HoldDone: (key: string, again: boolean, message: string?, ok: boolean) -> (),
	GotWeapon: (id: string) -> (), -- this player opened a gun crate
	GotRobot: (id: string) -> (), -- or a robot's
}

export type Hands = {
	Owner: Player,
	Plot: PlotService.Plot,
	Data: DataService.PlayerData,
	Hooks: Hooks,
	Carry: { string },
	Active: number,
	Cable: Cable?,
	LiveBeam: Beam?,
	LiveEnd: Attachment?,
	Hold: Hold?,
	Token: number,
	Running: boolean,
	Defense: TurretService.Defense?, -- set once the session's turrets exist
	-- This player's skills (Main keeps these up to date)
	HoldScale: number, -- time multiplier on holds
	ExtraSlots: number,
	Discount: number, -- price multiplier on orders
}

-- Cable endpoints on turrets are addressed "T<turret id>"
local function turretAt(h: Hands, where: any): TurretService.Turret?
	local id = if type(where) == "string" then string.match(where, "^T(%d+)$") else nil
	local defense = h.Defense
	return if id and defense then TurretService.Find(defense, id) else nil
end

local function findPlug(h: Hands, where: string, port: string): Attachment?
	local turret = turretAt(h, where)
	if turret then
		return TurretService.PlugOf(turret)
	end
	return PlotService.FindPlug(h.Plot, where, port)
end

local BuildService = {}
local allHands: { [Hands]: boolean } = {}

-- ── Helpers ──────────────────────────────────────────────────────────────

local function rootOf(h: Hands): BasePart?
	local character = h.Owner.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 then
		return nil
	end
	return character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function wherePosition(h: Hands, where: string): Vector3?
	local o = h.Plot.Origin
	if where == "Core" then
		return (o * CFrame.new(B.Core.X, 3, B.Core.Z)).Position
	elseif where == "Breaker" then
		return (o * CFrame.new(B.Breaker.X, 3, B.Breaker.Z)).Position
	elseif where == "Depot" then
		return (o * CFrame.new(B.Depot.X, 3, B.Depot.Z)).Position
	elseif where == "Matrix" then
		return (o * CFrame.new(Config.MatrixSpot.X, 3, Config.MatrixSpot.Z + 2)).Position
	elseif where == "Trash" then
		return (o * CFrame.new(Config.Trash.Spot.X, 3, Config.Trash.Spot.Z)).Position
	elseif where == "Desk" then
		return (o * CFrame.new(B.Desk.X, 3, B.Desk.Z + 2)).Position
	end
	local turret = turretAt(h, where)
	if turret then
		return turret.Position
	end
	local wheel = Config.WheelIndex(where)
	if wheel then
		local x, z = Config.WheelPosition(wheel)
		return (o * CFrame.new(x, 3, z + 1.5)).Position
	end
	local slot = tonumber(where)
	if not slot or slot % 1 ~= 0 or slot < 1 or slot > Config.MaxRacks then
		return nil
	end
	local x, z = Config.SlotPosition(slot)
	return (o * CFrame.new(x, 3, z + 1.5)).Position
end

local function near(h: Hands, where: string, extra: number?): boolean
	local root = rootOf(h)
	local pos = wherePosition(h, where)
	if not root or not pos then
		return false
	end
	local d = root.Position - pos
	return Vector3.new(d.X, 0, d.Z).Magnitude <= B.Reach + 4 + (extra or 0)
end

local function spend(h: Hands, cost: number): (boolean, string?)
	if h.Data.Cash < cost then
		return false, `Need {Format.Money(cost)}`
	end
	h.Data.Cash -= cost
	return true
end

local function slots(h: Hands): number
	return Config.Packs[h.Data.PackTier].Slots + h.ExtraSlots
end

local function palletSlots(h: Hands): number
	return (Config.Pallets[h.Data.PalletTier] or Config.Pallets[1]).Slots
end

local function countRacks(h: Hands): number
	local n = 0
	for _ in h.Data.Racks do
		n += 1
	end
	for _, id in h.Data.Stock do
		if id == "RackKit" then
			n += 1
		end
	end
	for _, id in h.Carry do
		if id == "RackKit" then
			n += 1
		end
	end
	return n
end

function BuildService.RackCost(h: Hands): number
	return Config.NextRackCost(countRacks(h))
end

local function countWheels(h: Hands): number
	local n = 0
	for _ in h.Data.Wheels do
		n += 1
	end
	for _, list in { h.Data.Stock, h.Carry } do
		for _, id in list do
			if id == "WheelKit" then
				n += 1
			end
		end
	end
	return n
end

function BuildService.WheelCost(h: Hands): number
	return Config.NextWheelCost(countWheels(h))
end

-- Index of a carried part of this kind: the active one if it fits, else the newest
-- The best part of that kind in your hands (the dearest one); between equals,
-- the one you have selected. `except` skips a part id: a swap wants something
-- other than what is already in the bay.
local function findCarried(h: Hands, kind: string, except: string?): number?
	local best: number?, bestCost = nil, -1
	for i = #h.Carry, 1, -1 do
		local part = Config.GetPart(h.Carry[i])
		if part and part.Kind == kind and part.Id ~= except then
			if part.Cost > bestCost or (part.Cost == bestCost and i == h.Active) then
				best, bestCost = i, part.Cost
			end
		end
	end
	return best
end

local function takeCarried(h: Hands, index: number): string
	local id = table.remove(h.Carry, index) :: string
	h.Active = math.clamp(h.Active, 1, math.max(#h.Carry, 1))
	return id
end

local KIND_NAMES = { Psu = "PSU", Switch = "Network Switch", Gpu = "GPU", Rack = "Rack Kit", Turret = "turret", Wheel = "Hamster Wheel Kit", Hamster = "hamster" }

-- ── Live cable in the player's hand ──────────────────────────────────────

local CABLE_COLORS = {
	Power = Color3.fromRGB(255, 140, 40),
	Net = Color3.fromRGB(40, 110, 230),
	Patch = Color3.fromRGB(235, 235, 240),
}

local function clearLive(h: Hands)
	if h.LiveBeam then
		h.LiveBeam:Destroy()
		h.LiveBeam = nil
	end
	if h.LiveEnd then
		h.LiveEnd:Destroy()
		h.LiveEnd = nil
	end
end

local function attachLive(h: Hands): boolean
	clearLive(h)
	local cable = h.Cable
	local character = h.Owner.Character
	if not cable or not character or not rootOf(h) then
		return false
	end
	local from = findPlug(h, cable.Where, cable.Port)
	local hand = (character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm") or character:FindFirstChild("HumanoidRootPart")) :: BasePart?
	if not from or not hand then
		return false
	end
	local grip = Instance.new("Attachment")
	grip.Name = "CableHand"
	grip.CFrame = CFrame.new(0, -0.2, 0) * CFrame.Angles(0, 0, math.pi / 2) -- X axis up: the cable hangs below the hand
	grip.Parent = hand
	local live = PlotService.Beam(from, grip, CABLE_COLORS[cable.Kind], if cable.Kind == "Patch" then 0.11 else 0.2, 2, 2, hand)
	live.Name = "LiveCable"
	CollectionService:AddTag(live, "LiveCable")
	live.Segments = 24
	h.LiveBeam = live
	h.LiveEnd = grip
	return true
end

local function dropCable(h: Hands)
	h.Cable = nil
	clearLive(h)
end

-- ── Sync ─────────────────────────────────────────────────────────────────

function BuildService.Sync(h: Hands)
	local owner = h.Owner
	owner:SetAttribute("Carry", table.concat(h.Carry, ","))
	owner:SetAttribute("CarryActive", h.Active)
	owner:SetAttribute("CarrySlots", slots(h))
	owner:SetAttribute("PackTier", h.Data.PackTier)
	owner:SetAttribute("StockCount", #h.Data.Stock)
	owner:SetAttribute("StockMax", palletSlots(h))
	owner:SetAttribute("PalletTier", h.Data.PalletTier)
	owner:SetAttribute("RackCost", BuildService.RackCost(h))
	owner:SetAttribute("WheelCost", BuildService.WheelCost(h))
	local cable = h.Cable
	owner:SetAttribute("Cable", if cable then cable.Kind else "")
	owner:SetAttribute("CableFrom", if cable then `{cable.Where}|{cable.Port}` else "")
end

local function changed(h: Hands)
	h.Hooks.Changed() -- refreshes money and calls Sync
end

-- Is the cable in hand still plugged into something that exists?
local function cableValid(h: Hands): boolean
	local cable = h.Cable
	if not cable then
		return true
	end
	if cable.Where == "Core" or cable.Where == "Breaker" then
		return true
	end
	if Config.WheelIndex(cable.Where) then
		local wheel = h.Data.Wheels[cable.Where]
		return wheel ~= nil and wheel.Built and wheel.Cable == 0
	end
	if string.sub(cable.Where, 1, 1) == "T" then
		local turret = turretAt(h, cable.Where)
		return turret ~= nil and turret.Record.Cable ~= 2
	end
	local rack = h.Data.Racks[cable.Where]
	local port = Config.GetPort(cable.Port)
	if not rack or not rack.Built or not port then
		return false
	end
	local state = rack.Bays[port.Bay]
	if not state then
		return false
	end
	if cable.Kind == "Power" then
		return rack.Power == 0
	elseif cable.Kind == "Net" then
		return rack.Net == 0
	end
	return true
end

local function applySlide(h: Hands)
	local hold = h.Hold
	if not hold or not hold.SlideStart then
		return
	end
	local bay = PlotService.FindBay(h.Plot, hold.Slot, hold.Bay)
	if bay then
		bay:SetAttribute("SlideStart", hold.SlideStart)
		bay:SetAttribute("SlideDuration", hold.SlideDuration)
		bay:SetAttribute("SlideTo", hold.SlideTo)
	end
end

-- Redraw one rack. Always go through here so a cable in hand and a part
-- mid-push survive the rebuild.
function BuildService.Render(h: Hands, slot: string)
	local rack = h.Data.Racks[slot]
	if not rack then
		return
	end
	PlotService.RenderRack(h.Plot, slot, rack)
	-- The rack is a new model now: everyone working on this layer gets their
	-- half-pushed part and dangling cable put back on it
	for other in allHands do
		if other.Plot == h.Plot then
			local hold = other.Hold
			if hold and hold.Slot == slot then
				applySlide(other)
			end
			if other.Cable then
				if not cableValid(other) or not attachLive(other) then
					dropCable(other)
					if other ~= h then
						BuildService.Sync(other)
					end
				end
			end
		end
	end
end

-- ── Click actions (each returns success, message) ────────────────────────

function BuildService.Order(h: Hands, partId: any): (boolean, string?)
	local part = Config.GetPart(partId)
	if not part then
		return false, "Unknown part"
	end
	if not near(h, "Desk", B.DeskReach - B.Reach) then
		return false, "Orders are placed at the computer"
	end
	if (part.Level or 0) > h.Data.MatrixLevel then
		return false, `Locked. The Matrix wants more from you first (level {part.Level})`
	end
	if #h.Data.Stock >= palletSlots(h) then
		return false, "Delivery pallet is full. Pick some crates up first, or upgrade the pallet."
	end
	if part.Kind == "Weapon" then
		if table.find(h.Data.Weapons, part.Id) then
			return false, `You already own the {part.Name}. Press F to switch guns.`
		elseif table.find(h.Data.Stock, part.Id) then
			return false, `The {part.Name} is waiting on the pallet. Pick it up.`
		end
	elseif part.Kind == "Robot" then
		if table.find(h.Data.Robots, part.Id) then
			return false, `You already have a {part.Name}. One is plenty.`
		elseif table.find(h.Data.Stock, part.Id) then
			return false, `The {part.Name} is waiting on the pallet. Click its crate to unpack it.`
		end
	end
	local cost = if part.Kind == "Rack" then BuildService.RackCost(h) elseif part.Kind == "Wheel" then BuildService.WheelCost(h) else part.Cost
	local ok, err = spend(h, math.floor(cost * h.Discount))
	if not ok then
		return false, err
	end
	table.insert(h.Data.Stock, part.Id)
	PlotService.RenderStock(h.Plot, h.Data.Stock)
	changed(h)
	return true, `{part.Name} delivered to the pallet`
end

function BuildService.PickUp(h: Hands, index: any): (boolean, string?)
	local i = tonumber(index)
	local id = if i then h.Data.Stock[i] else nil
	if not i or not id then
		return false, "Nothing there"
	end
	if not near(h, "Depot") then
		return false, "Get closer"
	end
	local gun = Config.GetWeapon(id)
	if gun then
		-- A gun crate is opened on the spot: it never goes on your back
		table.remove(h.Data.Stock, i)
		PlotService.RenderStock(h.Plot, h.Data.Stock)
		h.Hooks.GotWeapon(gun.Id)
		changed(h)
		return true, `{gun.Name} unpacked! It's in your hands. F switches guns.`
	end
	local robot = Config.GetRobot(id)
	if robot then
		table.remove(h.Data.Stock, i)
		PlotService.RenderStock(h.Plot, h.Data.Stock)
		h.Hooks.GotRobot(robot.Id)
		changed(h)
		return true, `{robot.Name} unpacked! It works by itself from here.`
	end
	if #h.Carry >= slots(h) then
		return false, `Your hands are full ({#h.Carry}/{slots(h)}). Upgrade your pack to carry more.`
	end
	table.remove(h.Data.Stock, i)
	table.insert(h.Carry, id)
	h.Active = #h.Carry
	PlotService.RenderStock(h.Plot, h.Data.Stock)
	PlotService.RenderCarry(h.Owner.Character, h.Carry)
	changed(h)
	local part = Config.GetPart(id) :: Config.Part
	return true, `Picked up {part.Name}`
end

function BuildService.Drop(h: Hands): (boolean, string?)
	if #h.Carry == 0 then
		return false, "You're not carrying anything"
	end
	if not near(h, "Depot") then
		return false, "Get closer"
	end
	if #h.Data.Stock >= palletSlots(h) then
		return false, "Delivery pallet is full"
	end
	local id = takeCarried(h, math.clamp(h.Active, 1, #h.Carry))
	table.insert(h.Data.Stock, id)
	PlotService.RenderStock(h.Plot, h.Data.Stock)
	PlotService.RenderCarry(h.Owner.Character, h.Carry)
	changed(h)
	return true, "Put it back on the pallet"
end

function BuildService.SetActive(h: Hands, index: any): (boolean, string?)
	local i = tonumber(index)
	if not i or not h.Carry[i] then
		return false, nil
	end
	h.Active = i
	changed(h)
	return true, nil
end

-- What a part sends back: half of what the next one of it would cost
local function refundOf(h: Hands, part: Config.Part, share: number): number
	local cost = if part.Kind == "Rack"
		then Config.NextRackCost(countRacks(h) - 1)
		elseif part.Kind == "Wheel" then Config.NextWheelCost(countWheels(h) - 1)
		else part.Cost
	return math.floor(cost * share)
end

-- Bins the part in hand at the trash can for part of its price back
function BuildService.Trash(h: Hands): (boolean, string?)
	if #h.Carry == 0 then
		return false, "Carry a part here to throw it away"
	end
	if not near(h, "Trash") then
		return false, "Get closer"
	end
	local index = math.clamp(h.Active, 1, #h.Carry)
	local part = Config.GetPart(h.Carry[index])
	local refund = if part then refundOf(h, part, Config.Trash.Refund) else 0 -- priced while it still counts
	takeCarried(h, index)
	h.Data.Cash += refund
	PlotService.RenderCarry(h.Owner.Character, h.Carry)
	changed(h)
	return true, `Binned the {if part then part.Name else "part"} for {Format.Money(refund)}`
end

function BuildService.SellCrate(h: Hands, index: any): (boolean, string?)
	local i = tonumber(index)
	local id = if i then h.Data.Stock[i] else nil
	local part = Config.GetPart(id)
	if not i or not part then
		return false, "Nothing there"
	end
	if not near(h, "Depot") then
		return false, "Get closer"
	end
	local refund = refundOf(h, part, B.SellRefund)
	table.remove(h.Data.Stock, i)
	h.Data.Cash += refund
	PlotService.RenderStock(h.Plot, h.Data.Stock)
	changed(h)
	return true, `Returned {part.Name} for {Format.Money(refund)}`
end

-- Pays up to `amount` toward the next Matrix level. Returns what was paid and
-- the level reached, if that finished it.
function BuildService.Invest(h: Hands, amount: number): (number, Config.MatrixLevel?)
	local data = h.Data
	local nextLevel = Config.MatrixLevels[data.MatrixLevel + 1]
	if not nextLevel then
		return 0, nil
	end
	local pay = math.floor(math.min(amount, data.Cash, nextLevel.Cost - data.MatrixPaid))
	if pay <= 0 then
		return 0, nil
	end
	data.Cash -= pay
	data.MatrixPaid += pay
	if data.MatrixPaid >= nextLevel.Cost then
		data.MatrixLevel = nextLevel.Level
		data.MatrixPaid = 0
		return pay, nextLevel
	end
	return pay, nil
end

local function levelUpText(level: Config.MatrixLevel): string
	return `MATRIX LEVEL {level.Level}: {string.upper(level.Name)}. {level.Line} Unlocked: {Config.MatrixUnlocks(level.Level)}`
end
BuildService.LevelUpText = levelUpText

-- Upgrades are bought at the computer too
function BuildService.AtDesk(h: Hands): boolean
	return near(h, "Desk", B.DeskReach - B.Reach)
end

-- Uses up a carried turret crate of this type. False if you aren't carrying one.
function BuildService.TakeTurret(h: Hands, typeId: string): boolean
	local index = if h.Carry[h.Active] == typeId then h.Active else table.find(h.Carry, typeId)
	if not index then
		return false
	end
	takeCarried(h, index)
	PlotService.RenderCarry(h.Owner.Character, h.Carry)
	return true
end

function BuildService.BuyPack(h: Hands): (boolean, string?)
	local nextPack = Config.Packs[h.Data.PackTier + 1]
	if not nextPack then
		return false, "Already maxed out!"
	end
	local ok, err = spend(h, nextPack.Cost)
	if not ok then
		return false, err
	end
	h.Data.PackTier += 1
	changed(h)
	return true, `Got the {nextPack.Name}! Carry {nextPack.Slots} parts at once.`
end

function BuildService.BuyPallet(h: Hands): (boolean, string?)
	local nextPallet = Config.Pallets[h.Data.PalletTier + 1]
	if not nextPallet then
		return false, "Already maxed out!"
	end
	if nextPallet.Level > h.Data.MatrixLevel then
		return false, `Locked. The Matrix wants more from you first (level {nextPallet.Level})`
	end
	local ok, err = spend(h, nextPallet.Cost)
	if not ok then
		return false, err
	end
	h.Data.PalletTier += 1
	changed(h)
	return true, `Got the {nextPallet.Name}! The pallet holds {nextPallet.Slots} crates.`
end

function BuildService.PlaceKit(h: Hands, slot: any): (boolean, string?)
	if type(slot) ~= "string" or not h.Plot.Pads[slot] then
		return false, "Invalid spot"
	end
	if h.Data.Racks[slot] then
		return false, "Spot already taken"
	end
	local index = findCarried(h, "Rack")
	if not index then
		return false, "Carry a Rack Kit here first (order one from the parts list)"
	end
	if not near(h, slot) then
		return false, "Get closer"
	end
	takeCarried(h, index)
	h.Data.Racks[slot] = Config.NewRack()
	BuildService.Render(h, slot)
	PlotService.RefreshPads(h.Plot, h.Data.Racks)
	PlotService.RenderCarry(h.Owner.Character, h.Carry)
	changed(h)
	return true, "Kit down. Hold click on it to assemble the rack."
end

-- ── Hamster wheels ───────────────────────────────────────────────────────

function BuildService.RenderWheel(h: Hands, key: string)
	local wheel = h.Data.Wheels[key]
	if not wheel then
		return
	end
	PlotService.RenderWheel(h.Plot, key, wheel)
	if h.Cable then
		if not cableValid(h) or not attachLive(h) then
			dropCable(h)
		end
	end
end

function BuildService.PlaceWheel(h: Hands, key: any): (boolean, string?)
	if not Config.WheelIndex(key) or not h.Plot.WheelPads[key] then
		return false, "Invalid spot"
	end
	if h.Data.Wheels[key] then
		return false, "Spot already taken"
	end
	local index = findCarried(h, "Wheel")
	if not index then
		return false, "Carry a Hamster Wheel Kit here first (order one at the computer)"
	end
	if not near(h, key) then
		return false, "Get closer"
	end
	takeCarried(h, index)
	h.Data.Wheels[key] = Config.NewWheel()
	BuildService.RenderWheel(h, key)
	PlotService.RefreshWheelPads(h.Plot, h.Data.Wheels)
	PlotService.RenderCarry(h.Owner.Character, h.Carry)
	changed(h)
	return true, "Kit down. Hold click on it to assemble the wheel."
end

-- Puts the carried hamster in. One already running there comes out into your hands.
function BuildService.PutHamster(h: Hands, key: any): (boolean, string?)
	local wheel = if Config.WheelIndex(key) then h.Data.Wheels[key] else nil
	if not wheel or not wheel.Built then
		return false, "Assemble the wheel first"
	end
	local index = findCarried(h, "Hamster")
	if not index then
		return false, "You're not carrying a hamster"
	end
	if not near(h, key) then
		return false, "Get closer"
	end
	local old = wheel.Hamster
	local id = h.Carry[index]
	if old == id then
		return false, "The same kind of hamster is already running here"
	end
	wheel.Hamster = id
	if old then
		h.Carry[index] = old
	else
		takeCarried(h, index)
	end
	BuildService.RenderWheel(h, key)
	PlotService.RenderCarry(h.Owner.Character, h.Carry)
	changed(h)
	local hamster = Config.GetHamster(id) :: Config.Hamster
	if old then
		return true, `{hamster.Name} swapped in. The old one is in your hands.`
	end
	return true, if wheel.Cable == 2 then `{hamster.Name} is running! +{Format.Watts(hamster.Watts)}` else `{hamster.Name} is in. Now cable the wheel to the breaker.`
end

function BuildService.TakeHamster(h: Hands, key: any): (boolean, string?)
	local wheel = if Config.WheelIndex(key) then h.Data.Wheels[key] else nil
	local id = if wheel then wheel.Hamster else nil
	if not wheel or not id then
		return false, "No hamster in there"
	end
	if not near(h, key) then
		return false, "Get closer"
	end
	if #h.Carry >= slots(h) then
		return false, "Your hands are full"
	end
	wheel.Hamster = nil
	table.insert(h.Carry, id)
	h.Active = #h.Carry
	BuildService.RenderWheel(h, key)
	PlotService.RenderCarry(h.Owner.Character, h.Carry)
	changed(h)
	return true, `Took the {(Config.GetHamster(id) :: Config.Hamster).Name} out`
end

function BuildService.Insert(h: Hands, slot: any, bayId: any): (boolean, string?)
	local rack = if type(slot) == "string" then h.Data.Racks[slot] else nil
	local bay = Config.GetBay(bayId)
	if not rack or not rack.Built or not bay then
		return false, "No bay there"
	end
	if rack.Bays[bay.Id] then
		return false, "That bay is taken"
	end
	local index = findCarried(h, bay.Kind)
	if not index then
		return false, `That bay takes a {KIND_NAMES[bay.Kind]}. You're not carrying one.`
	end
	if not near(h, slot) then
		return false, "Get closer"
	end
	local id = takeCarried(h, index)
	rack.Bays[bay.Id] = { Id = id, Seated = false }
	BuildService.Render(h, slot)
	PlotService.RenderCarry(h.Owner.Character, h.Carry)
	changed(h)
	local part = Config.GetPart(id) :: Config.Part
	return true, `{part.Name} on the rails. Hold click to push it in.`
end

-- What plugging into (where, port) means right now
local function endpoint(h: Hands, where: any, portId: any): (Cable?, string?)
	if where == "Core" then
		return { Kind = "Net", Where = "Core", Port = "", Role = "Source" }, nil
	elseif where == "Breaker" then
		return { Kind = "Power", Where = "Breaker", Port = "", Role = "Source" }, nil
	end
	if type(where) == "string" and string.sub(where, 1, 1) == "T" then
		local turret = turretAt(h, where)
		if not turret then
			return nil, "No turret there"
		elseif turret.Record.Cable == 2 then
			return nil, "Already powered"
		end
		return { Kind = "Power", Where = where, Port = "Power", Role = "Sink" }, nil
	end
	if Config.WheelIndex(where) then
		local wheel = h.Data.Wheels[where]
		if not wheel or not wheel.Built then
			return nil, "Assemble the wheel first"
		elseif wheel.Cable == 2 then
			return nil, "Already connected"
		end
		return { Kind = "Power", Where = where, Port = "Out", Role = "Sink" }, nil
	end
	local rack = if type(where) == "string" then h.Data.Racks[where] else nil
	local port = Config.GetPort(portId)
	if not rack or not rack.Built or not port then
		return nil, "No port there"
	end
	local state = rack.Bays[port.Bay]
	if not state then
		return nil, "No port there"
	end
	if port.Cable == "Power" or port.Cable == "Net" then
		local current = if port.Cable == "Power" then rack.Power else rack.Net
		if not state.Seated then
			return nil, "Push that part in first"
		elseif current == 2 then
			return nil, "Already plugged in"
		elseif current == 1 then
			return nil, "The cable is lying right here. Hold click to plug it back in."
		end
		return { Kind = port.Cable, Where = where, Port = port.Id, Role = "Sink" }, nil
	end
	if port.Index then
		if not state.Seated then
			return nil, "Push the switch in first"
		end
		for _, used in rack.Patch do
			if used == port.Index then
				return nil, "That switch port is in use"
			end
		end
		return { Kind = "Patch", Where = where, Port = port.Id, Role = "B" }, nil
	end
	if rack.Patch[port.Id] then
		return nil, "That GPU is already patched in"
	end
	return { Kind = "Patch", Where = where, Port = port.Id, Role = "A" }, nil
end

function BuildService.DropCable(h: Hands): (boolean, string?)
	if not h.Cable then
		return false, nil
	end
	dropCable(h)
	changed(h)
	return true, "Cable put away"
end

function BuildService.Port(h: Hands, where: any, portId: any): (boolean, string?)
	local target, err = endpoint(h, where, portId)
	if not target then
		return false, err
	end
	if not near(h, target.Where) then
		return false, "Get closer"
	end
	local held = h.Cable
	if not held then
		h.Cable = target
		if not attachLive(h) then
			dropCable(h)
			return false, "Can't reach that"
		end
		changed(h)
		return true, nil
	end
	if held.Where == target.Where and held.Port == target.Port then
		return BuildService.DropCable(h)
	end
	if held.Kind ~= target.Kind then
		return false, `You're holding a {string.lower(held.Kind)} cable. That's not where it goes.`
	end
	if held.Role == target.Role then
		return false, if held.Kind == "Patch" then "Patch cables go from a GPU port to a switch port" else "Wrong end. Plug it into a rack."
	end

	if held.Kind == "Patch" then
		if held.Where ~= target.Where then
			return false, "Patch cables only reach within one rack"
		end
		local rack = h.Data.Racks[target.Where]
		local gpuEnd = if held.Role == "A" then held else target
		local switchEnd = if held.Role == "A" then target else held
		local port = Config.GetPort(switchEnd.Port) :: Config.PortInfo
		local ok, why = spend(h, B.PatchCost)
		if not ok then
			return false, why
		end
		rack.Patch[gpuEnd.Port] = port.Index :: number
		dropCable(h)
		BuildService.Render(h, target.Where)
		changed(h)
		return true, "Patched in!"
	end

	local sink = if held.Role == "Sink" then held else target
	local turret = turretAt(h, sink.Where)
	if turret and h.Defense then
		local cost = Config.TurretCableCost(turret.Record.X, turret.Record.Z, turret.Type.Footprint)
		local ok, why = spend(h, cost)
		if not ok then
			return false, `{why} for this cable run`
		end
		dropCable(h)
		TurretService.Connect(h.Defense, turret)
		changed(h)
		return true, `{turret.Type.Name} powered up  (draws {Format.Watts(turret.Type.Watts)})`
	end
	local wheelIndex = Config.WheelIndex(sink.Where)
	if wheelIndex then
		local wheel = h.Data.Wheels[sink.Where]
		local cost = Config.WheelCableCost(wheelIndex)
		local ok, why = spend(h, cost)
		if not ok then
			return false, `{why} for this cable run`
		end
		wheel.Cable = 2
		dropCable(h)
		BuildService.RenderWheel(h, sink.Where)
		changed(h)
		local hamster = Config.GetHamster(wheel.Hamster)
		return true, if hamster then `Wheel connected! +{Format.Watts(hamster.Watts)}` else `Wheel connected ({Format.Money(cost)} of cable). It still needs a hamster.`
	end
	local rack = h.Data.Racks[sink.Where]
	local cost = Config.CableCost(held.Kind, tonumber(sink.Where) :: number)
	local ok, why = spend(h, cost)
	if not ok then
		return false, `{why} for this cable run`
	end
	if held.Kind == "Power" then
		rack.Power = 2
	else
		rack.Net = 2
	end
	dropCable(h)
	BuildService.Render(h, sink.Where)
	changed(h)
	return true, if held.Kind == "Power" then `Power connected ({Format.Money(cost)} of cable)` else `Uplink connected ({Format.Money(cost)} of cable)`
end

-- ── Holds: assemble, push in, pull out, re-plug ──────────────────────────

local function clearSlide(h: Hands, hold: Hold)
	local bay = PlotService.FindBay(h.Plot, hold.Slot, hold.Bay)
	if bay then
		bay:SetAttribute("SlideStart", nil)
	end
end

-- Returns the hold's duration, or nil and why it can't start
local function holdCheck(h: Hands, action: string, slot: string, bayId: string): (number?, string?)
	if action == "Feed" then
		local nextLevel = Config.MatrixLevels[h.Data.MatrixLevel + 1]
		if not nextLevel then
			return nil, "The Matrix wants nothing more. For now."
		elseif not near(h, "Matrix") then
			return nil, "Get closer"
		elseif h.Data.Cash < 1 then
			return nil, "You have nothing to offer"
		end
		return Config.MatrixFeedTime, nil
	end
	if action == "AssembleWheel" then
		local wheel = h.Data.Wheels[slot]
		if not wheel then
			return nil, "Nothing there"
		elseif not near(h, slot) then
			return nil, "Get closer"
		end
		return if wheel.Built then nil else B.AssembleStepTime, "Already built"
	end
	local rack = h.Data.Racks[slot]
	if not rack then
		return nil, "Nothing there"
	end
	if not near(h, slot) then
		return nil, "Get closer"
	end
	if action == "Assemble" then
		return if rack.Built then nil else B.AssembleStepTime, "Already built"
	end
	if not rack.Built then
		return nil, "Assemble the rack first"
	end
	if action == "Replug" then
		local port = Config.GetPort(bayId)
		if not port or (port.Cable ~= "Power" and port.Cable ~= "Net") then
			return nil, "Nothing to plug in"
		end
		local state = rack.Bays[port.Bay]
		local current = if port.Cable == "Power" then rack.Power else rack.Net
		if current ~= 1 then
			return nil, "Nothing to plug in"
		elseif not state or not state.Seated then
			return nil, "Push that part in first"
		end
		return B.ReplugTime, nil
	end
	local bay = Config.GetBay(bayId)
	local state = if bay then rack.Bays[bay.Id] else nil
	if not bay or not state then
		return nil, "That bay is empty"
	end
	if action == "Push" then
		if state.Seated then
			return nil, "Already seated"
		end
		return (B.PushTime :: any)[bay.Kind] or 1.2, nil
	elseif action == "Pull" then
		if #h.Carry >= slots(h) then
			return nil, "Your hands are full"
		end
		return B.PullTime, nil
	elseif action == "Swap" then
		local index = findCarried(h, bay.Kind, state.Id)
		if not state.Seated then
			return nil, "Push that part in first"
		elseif not index then
			return nil, if findCarried(h, bay.Kind) then "That is the same part" else `Carry a {KIND_NAMES[bay.Kind]} here to swap it in`
		elseif h.Carry[index] == state.Id then
			return nil, "That is the same part"
		end
		return B.SwapTime, nil
	end
	return nil, "Bad request"
end

local runHold: (h: Hands, action: string, slot: string, bayId: string) -> ()

-- Applies a finished hold. Returns (again, message)
local function holdFinish(h: Hands, hold: Hold): (boolean, string?)
	local action = hold.Action
	if action == "Feed" then
		local nextLevel = Config.MatrixLevels[h.Data.MatrixLevel + 1]
		local _, reached = BuildService.Invest(h, math.max(math.ceil(nextLevel.Cost * Config.MatrixFeedShare), 1))
		if reached then
			return false, levelUpText(reached)
		end
		return h.Data.Cash >= 1, nil
	end
	if action == "AssembleWheel" then
		local wheel = h.Data.Wheels[hold.Slot]
		wheel.Progress += 1
		if wheel.Progress >= Config.Power.AssembleSteps then
			wheel.Built = true
			wheel.Progress = 0
			return false, "Wheel assembled! It needs a hamster and a cable to the breaker."
		end
		return true, nil
	end
	local rack = h.Data.Racks[hold.Slot]
	if action == "Assemble" then
		rack.Progress += 1
		if rack.Progress >= B.AssembleSteps then
			rack.Built = true
			rack.Progress = 0
			return false, "Rack assembled! It needs a PSU, a switch and cables."
		end
		return true, nil
	elseif action == "Replug" then
		local port = Config.GetPort(hold.Bay) :: Config.PortInfo
		if port.Cable == "Power" then
			rack.Power = 2
		else
			rack.Net = 2
		end
		return false, "Plugged back in"
	end
	local state = rack.Bays[hold.Bay]
	local part = Config.GetPart(state.Id) :: Config.Part
	if action == "Push" then
		state.Seated = true
		return false, `{part.Name} seated`
	elseif action == "Swap" then
		-- The new part goes straight onto the old one's cables; the old one comes out into your hands
		local index = findCarried(h, part.Kind, part.Id) :: number
		local incoming = Config.GetPart(h.Carry[index]) :: Config.Part
		h.Carry[index] = part.Id
		state.Id = incoming.Id
		PlotService.RenderCarry(h.Owner.Character, h.Carry)
		return false, `Swapped in the {incoming.Name}. The {part.Name} is in your hands.`
	end
	-- Pull: the part comes out into your hands; its cables are left hanging
	rack.Bays[hold.Bay] = nil
	if hold.Bay == "Psu" and rack.Power == 2 then
		rack.Power = 1
	elseif hold.Bay == "Switch" and rack.Net == 2 then
		rack.Net = 1
	end
	table.insert(h.Carry, part.Id)
	h.Active = #h.Carry
	PlotService.RenderCarry(h.Owner.Character, h.Carry)
	return false, `Pulled out the {part.Name}`
end

runHold = function(h: Hands, action: string, slot: string, bayId: string)
	local key = `{action}|{slot}|{bayId}`
	local duration, why = holdCheck(h, action, slot, bayId)
	if not duration then
		h.Hold = nil
		h.Hooks.HoldDone(key, false, why, false)
		return
	end
	if action ~= "Feed" then
		duration *= h.HoldScale
	end
	h.Token += 1
	local hold: Hold = { Action = action, Slot = slot, Bay = bayId, Key = key, Token = h.Token }
	h.Hold = hold
	if action == "Push" or action == "Pull" then
		local rack = h.Data.Racks[slot]
		local seated = rack.Bays[bayId].Seated
		if action == "Push" or seated then
			hold.SlideStart = Workspace:GetServerTimeNow()
			hold.SlideDuration = duration
			hold.SlideTo = if action == "Push" then -B.SlideOut else B.SlideOut
			applySlide(h)
		end
	end
	task.delay(duration, function()
		if not h.Running or h.Hold ~= hold then
			return
		end
		h.Hold = nil
		if not holdCheck(h, action, slot, bayId) then
			clearSlide(h, hold)
			h.Hooks.HoldDone(key, false, nil, false)
			return
		end
		local again, message = holdFinish(h, hold)
		if action == "AssembleWheel" then
			BuildService.RenderWheel(h, slot)
		elseif action == "Feed" then
			-- nothing to redraw here: the obelisk is refreshed with the money
		else
			BuildService.Render(h, slot)
		end
		changed(h)
		h.Hooks.HoldDone(key, again, message, true)
		if again then
			runHold(h, action, slot, bayId)
		end
	end)
end

function BuildService.StartHold(h: Hands, action: any, slot: any, bayId: any)
	if type(action) ~= "string" or type(slot) ~= "string" or type(bayId) ~= "string" then
		return
	end
	if action ~= "Assemble" and action ~= "Push" and action ~= "Pull" and action ~= "Swap" and action ~= "Replug" and action ~= "AssembleWheel" and action ~= "Feed" then
		return
	end
	BuildService.StopHold(h)
	runHold(h, action, slot, bayId)
end

function BuildService.StopHold(h: Hands)
	local hold = h.Hold
	if hold then
		h.Hold = nil
		clearSlide(h, hold)
	end
end

-- ── Hooks for the rest of the game ───────────────────────────────────────

-- Adds a crate to the pallet (e.g. a GPU won back from a gnome). False if full.
function BuildService.Store(h: Hands, partId: string): boolean
	if #h.Data.Stock >= palletSlots(h) + 8 or not Config.GetPart(partId) then
		return false
	end
	table.insert(h.Data.Stock, partId)
	PlotService.RenderStock(h.Plot, h.Data.Stock)
	BuildService.Sync(h)
	return true
end

function BuildService.OnCharacter(h: Hands, character: Model)
	BuildService.StopHold(h)
	dropCable(h)
	PlotService.RenderCarry(character, h.Carry)
	BuildService.Sync(h)
end

function BuildService.New(owner: Player, plot: PlotService.Plot, data: DataService.PlayerData, hooks: Hooks): Hands
	local h: Hands = {
		Owner = owner,
		Plot = plot,
		Data = data,
		Hooks = hooks,
		Carry = {},
		Active = 1,
		Cable = nil,
		LiveBeam = nil,
		LiveEnd = nil,
		Hold = nil,
		Token = 0,
		Running = true,
		Defense = nil,
		HoldScale = 1,
		ExtraSlots = 0,
		Discount = 1,
	}
	allHands[h] = true
	PlotService.RenderStock(plot, data.Stock)
	for key, wheel in data.Wheels do
		PlotService.RenderWheel(plot, key, wheel)
	end
	PlotService.RefreshWheelPads(plot, data.Wheels)
	BuildService.Sync(h)
	return h
end

-- Carried parts go back to the pallet so they're saved.
function BuildService.Stop(h: Hands)
	h.Running = false
	allHands[h] = nil
	h.Hold = nil
	dropCable(h)
	for _, id in h.Carry do
		table.insert(h.Data.Stock, id)
	end
	table.clear(h.Carry)
end

-- A dragged cable snaps back if you die or wander too far with it
task.spawn(function()
	while true do
		task.wait(0.5)
		for h in allHands do
			local cable = h.Cable
			if cable then
				local root = rootOf(h)
				local from = wherePosition(h, cable.Where)
				local limit = if cable.Kind == "Patch" then 22 else B.MaxCableDrag
				if not root or not from or (root.Position - from).Magnitude > limit then
					dropCable(h)
					BuildService.Sync(h)
					h.Hooks.Notify("The cable slipped out of your hands", "bad")
				end
			end
		end
	end
end)

return BuildService
