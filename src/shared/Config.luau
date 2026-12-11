--!strict
-- All tunable game numbers live here.

local Config = {}

Config.DataStoreName = "DatacenterTycoon_v1"
Config.StartingCash = 25
Config.TickSeconds = 1
Config.AutosaveSeconds = 60

-- The endless warehouse. Racks sit on a grid that grows row by row away from spawn.
Config.Warehouse = {
	Columns = 8,
	SpacingX = 12,
	SpacingZ = 14,
	FirstRowZ = -20, -- relative to the plot origin; rows continue toward -Z
	CeilingHeight = 28,
	PlotSpacing = 10000, -- each player gets their own endless space, far apart
	Bounds = 3000, -- invisible walls this far from the plot origin
}
Config.MaxRacks = 512

-- Local (x, z) of a pad slot relative to the plot origin
function Config.SlotPosition(slot: number): (number, number)
	local w = Config.Warehouse
	local row = math.ceil(slot / w.Columns)
	local col = (slot - 1) % w.Columns + 1
	local x = (col - (w.Columns + 1) / 2) * w.SpacingX
	local z = w.FirstRowZ - (row - 1) * w.SpacingZ
	return x, z
end

Config.Rack = {
	BaseCost = 40,
	CostGrowth = 1.2,
	BaseIncome = 1, -- $/s for an empty but cabled rack
	GpuSlots = 4,
}

export type Gpu = {
	Id: string,
	Name: string,
	Tier: number,
	Cost: number,
	Income: number,
	Watts: number, -- power draw; the rack's PSU has to cover all its GPUs
	Color: Color3,
}

Config.Gpus = {
	{ Id = "Basic", Name = "Basic GPU", Tier = 1, Cost = 20, Income = 1, Watts = 60, Color = Color3.fromRGB(80, 210, 120) },
	{ Id = "Pro", Name = "Pro GPU", Tier = 2, Cost = 180, Income = 7, Watts = 150, Color = Color3.fromRGB(70, 150, 255) },
	{ Id = "Accel", Name = "AI Accelerator", Tier = 3, Cost = 1500, Income = 45, Watts = 400, Color = Color3.fromRGB(200, 90, 255) },
} :: { Gpu }

local gpusById: { [string]: Gpu } = {}
for _, gpu in Config.Gpus do
	gpusById[gpu.Id] = gpu
end

function Config.GetGpu(id: any): Gpu?
	if type(id) ~= "string" then
		return nil
	end
	return gpusById[id]
end

-- Cost of the next rack when you already own `owned` racks (the free starter counts).
function Config.NextRackCost(owned: number): number
	return math.floor(Config.Rack.BaseCost * Config.Rack.CostGrowth ^ math.max(owned - 1, 0))
end

-- ── Building a server ────────────────────────────────────────────────────
-- Nothing is instant: parts are ordered to the delivery pallet, carried to the
-- rack, slotted into a bay, pushed home, and then cabled up by hand.

export type Part = {
	Id: string,
	Name: string,
	Kind: string, -- "Rack", "Psu", "Switch", "Gpu", "Turret", "Wheel" or "Hamster"
	Cost: number, -- the rack kit's real price grows with every rack (NextRackCost)
	Color: Color3,
	Spec: string, -- short line for the catalog
	Capacity: number?, -- PSU: watts it can deliver. Hamster: watts it generates
	Watts: number?, -- GPU: watts it draws
}

Config.Parts = {
	{ Id = "RackKit", Name = "Rack Kit", Kind = "Rack", Cost = 0, Color = Color3.fromRGB(80, 170, 255), Spec = "Flat-pack rack" },
	{ Id = "Psu1", Name = "PSU 300W", Kind = "Psu", Cost = 15, Capacity = 300, Color = Color3.fromRGB(240, 200, 60), Spec = "Powers 4 Basic GPUs" },
	{ Id = "Psu2", Name = "PSU 800W", Kind = "Psu", Cost = 120, Capacity = 800, Color = Color3.fromRGB(255, 150, 50), Spec = "Powers 4 Pro GPUs" },
	{ Id = "Psu3", Name = "PSU 2000W", Kind = "Psu", Cost = 900, Capacity = 2000, Color = Color3.fromRGB(255, 80, 60), Spec = "Powers 4 Accelerators" },
	{ Id = "Switch", Name = "Network Switch", Kind = "Switch", Cost = 25, Color = Color3.fromRGB(60, 190, 230), Spec = "4 ports + uplink" },
} :: { Part }
for _, gpu in Config.Gpus do
	table.insert(Config.Parts, {
		Id = gpu.Id,
		Name = gpu.Name,
		Kind = "Gpu",
		Cost = gpu.Cost,
		Color = gpu.Color,
		Watts = gpu.Watts,
		Spec = `+${gpu.Income}/s, {gpu.Watts}W`,
	})
end

local partsById: { [string]: Part } = {}
for _, part in Config.Parts do
	partsById[part.Id] = part
end

function Config.GetPart(id: any): Part?
	if type(id) ~= "string" then
		return nil
	end
	return partsById[id]
end

-- Bays in a rack, top to bottom. Y is the bay centre relative to the rack
-- body's centre; the rack front faces +Z.
export type BayInfo = { Id: string, Kind: string, Y: number, Height: number }
Config.Bays = {
	{ Id = "G1", Kind = "Gpu", Y = 2.95, Height = 1.15 },
	{ Id = "G2", Kind = "Gpu", Y = 1.65, Height = 1.15 },
	{ Id = "G3", Kind = "Gpu", Y = 0.35, Height = 1.15 },
	{ Id = "G4", Kind = "Gpu", Y = -0.95, Height = 1.15 },
	{ Id = "Switch", Kind = "Switch", Y = -2.15, Height = 0.8 },
	{ Id = "Psu", Kind = "Psu", Y = -3.1, Height = 0.9 },
} :: { BayInfo }

local baysById: { [string]: BayInfo } = {}
for _, bay in Config.Bays do
	baysById[bay.Id] = bay
end

function Config.GetBay(id: any): BayInfo?
	if type(id) ~= "string" then
		return nil
	end
	return baysById[id]
end

-- Sockets on the front of a rack. Cable is "Power", "Net" or "Patch".
export type PortInfo = { Id: string, Bay: string, X: number, Cable: string, Index: number? }
Config.Ports = {
	{ Id = "Power", Bay = "Psu", X = -1.3, Cable = "Power" },
	{ Id = "Uplink", Bay = "Switch", X = -1.3, Cable = "Net" },
	{ Id = "S1", Bay = "Switch", X = 0.0, Cable = "Patch", Index = 1 },
	{ Id = "S2", Bay = "Switch", X = 0.45, Cable = "Patch", Index = 2 },
	{ Id = "S3", Bay = "Switch", X = 0.9, Cable = "Patch", Index = 3 },
	{ Id = "S4", Bay = "Switch", X = 1.35, Cable = "Patch", Index = 4 },
	{ Id = "G1", Bay = "G1", X = 1.35, Cable = "Patch" },
	{ Id = "G2", Bay = "G2", X = 1.35, Cable = "Patch" },
	{ Id = "G3", Bay = "G3", X = 1.35, Cable = "Patch" },
	{ Id = "G4", Bay = "G4", X = 1.35, Cable = "Patch" },
} :: { PortInfo }

local portsById: { [string]: PortInfo } = {}
for _, port in Config.Ports do
	portsById[port.Id] = port
end

function Config.GetPort(id: any): PortInfo?
	if type(id) ~= "string" then
		return nil
	end
	return portsById[id]
end

Config.Build = {
	Reach = 13, -- how close you must stand to work on something
	SlideOut = 1.7, -- how far an unseated part sticks out of its bay
	AssembleSteps = 4,
	AssembleStepTime = 1.0, -- seconds of holding per step
	PushTime = { Gpu = 1.1, Switch = 1.3, Psu = 1.6 },
	PullTime = 1.0,
	ReplugTime = 0.8,
	PowerPerStud = 0.5, -- cable is sold by the stud: far racks cost more to wire
	NetPerStud = 0.5,
	PatchCost = 2,
	MaxCableDrag = 260, -- a dragged cable snaps back past this
	StockMax = 12, -- crates that fit on the delivery pallet
	SellRefund = 0.5,
	-- Plot-local (x, z) of the floor-standing fixtures
	Depot = Vector3.new(-14, 0, 6),
	Core = Vector3.new(0, 0, -6),
	Breaker = Vector3.new(10, 0, -6),
	Desk = Vector3.new(14, 0, 8),
	DeskReach = 16, -- the computer only takes orders while you're standing at it
}

-- ── Hamster power ────────────────────────────────────────────────────────
-- The breaker cabinet only supplies a trickle on its own. More power comes
-- from hamster wheels: set a wheel kit down on a wheel pad, assemble it, put a
-- hamster in, and run a cable from the breaker to the wheel's generator.

export type Hamster = { Id: string, Name: string, Tier: number, Cost: number, Watts: number, Color: Color3, Spin: number }
Config.Hamsters = {
	{ Id = "Ham1", Name = "Dwarf Hamster", Tier = 1, Cost = 45, Watts = 250, Color = Color3.fromRGB(226, 196, 150), Spin = 1.2 },
	{ Id = "Ham2", Name = "Syrian Hamster", Tier = 2, Cost = 350, Watts = 900, Color = Color3.fromRGB(232, 150, 60), Spin = 1.8 },
	{ Id = "Ham3", Name = "Gym Hamster", Tier = 3, Cost = 3000, Watts = 3500, Color = Color3.fromRGB(140, 90, 60), Spin = 2.6 },
	{ Id = "Ham4", Name = "Cyber Hamster", Tier = 4, Cost = 28000, Watts = 15000, Color = Color3.fromRGB(150, 160, 175), Spin = 3.6 },
	{ Id = "Ham5", Name = "Nuclear Hamster", Tier = 5, Cost = 300000, Watts = 70000, Color = Color3.fromRGB(120, 255, 90), Spin = 5 },
	{ Id = "Ham6", Name = "Quantum Hamster", Tier = 6, Cost = 4000000, Watts = 400000, Color = Color3.fromRGB(190, 110, 255), Spin = 7 },
} :: { Hamster }

local hamstersById: { [string]: Hamster } = {}
for _, hamster in Config.Hamsters do
	hamstersById[hamster.Id] = hamster
end

function Config.GetHamster(id: any): Hamster?
	if type(id) ~= "string" then
		return nil
	end
	return hamstersById[id]
end

Config.Power = {
	BaseSupply = 300, -- watts the breaker gives you for free
	MaxWheels = 12,
	Columns = 4,
	WheelCost = 60,
	WheelGrowth = 1.5,
	AssembleSteps = 3,
	CablePerStud = 0.5,
}

export type Wheel = {
	Built: boolean,
	Progress: number,
	Hamster: string?, -- hamster id running in it
	Cable: number, -- 0 = not connected, 2 = cabled to the breaker
}

function Config.NewWheel(): Wheel
	return { Built = false, Progress = 0, Hamster = nil, Cable = 0 }
end

function Config.NextWheelCost(owned: number): number
	return math.floor(Config.Power.WheelCost * Config.Power.WheelGrowth ^ math.max(owned, 0))
end

-- Wheel keys are "W1".."W12"
function Config.WheelIndex(key: any): number?
	local n = if type(key) == "string" then tonumber(string.match(key, "^W(%d+)$")) else nil
	return if n and n >= 1 and n <= Config.Power.MaxWheels then n else nil
end

-- Plot-local (x, z) of a wheel pad: rows to the right of the breaker cabinet
function Config.WheelPosition(index: number): (number, number)
	local col = (index - 1) % Config.Power.Columns
	local row = (index - 1) // Config.Power.Columns
	return 25 + col * 9, -6 + row * 9
end

-- How many wheel pads are painted: every used row plus room for the next wheel
function Config.WheelPadCount(wheels: { [string]: any }): number
	local furthest = 0
	for key in wheels do
		furthest = math.max(furthest, Config.WheelIndex(key) or 0)
	end
	local columns = Config.Power.Columns
	return math.min(math.ceil((furthest + 1) / columns) * columns, Config.Power.MaxWheels)
end

-- Floor run from a wheel's generator back to the side of the breaker
function Config.WheelCableRoute(index: number): { Vector3 }
	local x, z = Config.WheelPosition(index)
	local row = (index - 1) // Config.Power.Columns
	local lane = 20 + row * 0.3
	local b = Config.Build.Breaker
	local y = 1.12
	return {
		Vector3.new(x + 2.1, y, z + 2.6),
		Vector3.new(lane, y, z + 2.6),
		Vector3.new(lane, y, b.Z + row * 0.3),
		Vector3.new(b.X + 2.1, y, b.Z + row * 0.3),
	}
end

function Config.WheelCableCost(index: number): number
	local route = Config.WheelCableRoute(index)
	local length = 4
	for i = 2, #route do
		length += (route[i] - route[i - 1]).Magnitude
	end
	return math.ceil(length * Config.Power.CablePerStud)
end

function Config.WheelWatts(wheel: Wheel): number
	local hamster = if wheel.Built and wheel.Cable == 2 then hamstersById[wheel.Hamster or ""] else nil
	return if hamster then hamster.Watts else 0
end

-- The network core carries every GPU's traffic. Each GPU needs as much
-- bandwidth as it earns per second; past the core's capacity, GPU income is
-- scaled down to what fits.
export type CoreTier = { Tier: number, Name: string, Cost: number, Capacity: number }
Config.CoreTiers = {
	{ Tier = 1, Name = "Office Switch", Cost = 0, Capacity = 10 },
	{ Tier = 2, Name = "Rack Router", Cost = 400, Capacity = 60 },
	{ Tier = 3, Name = "Core Router", Cost = 6000, Capacity = 400 },
	{ Tier = 4, Name = "Fiber Backbone", Cost = 70000, Capacity = 2500 },
	{ Tier = 5, Name = "Hyperscale Spine", Cost = 900000, Capacity = 20000 },
	{ Tier = 6, Name = "Planetary Mesh", Cost = 12000000, Capacity = 100000 },
} :: { CoreTier }

-- What you can carry on your back at once
Config.Packs = {
	{ Tier = 1, Name = "Bare Hands", Cost = 0, Slots = 1 },
	{ Tier = 2, Name = "Backpack", Cost = 150, Slots = 2 },
	{ Tier = 3, Name = "Pack Frame", Cost = 2500, Slots = 4 },
	{ Tier = 4, Name = "Exo-Frame", Cost = 40000, Slots = 8 },
}

export type BayState = { Id: string, Seated: boolean }
export type Rack = {
	Built: boolean,
	Progress: number, -- assembly steps done while Built is false
	Bays: { [string]: BayState }, -- bay id -> the part in it
	Patch: { [string]: number }, -- GPU bay id -> switch port it is patched to
	Power: number, -- 0 = no cable, 1 = cable run but unplugged, 2 = plugged in
	Net: number,
}

function Config.NewRack(): Rack
	return { Built = false, Progress = 0, Bays = {}, Patch = {}, Power = 0, Net = 0 }
end

-- The free rack every new player starts with: powered and networked, no GPUs.
function Config.StarterRack(): Rack
	return {
		Built = true,
		Progress = 0,
		Bays = { Psu = { Id = "Psu1", Seated = true }, Switch = { Id = "Switch", Seated = true } },
		Patch = {},
		Power = 2,
		Net = 2,
	}
end

export type RackStatus = {
	Online: boolean,
	Text: string, -- what's wrong, or "" when online
	Income: number,
	Watts: number,
	Capacity: number,
}

-- Is the GPU in this bay actually earning? (seated, patched, rack online is checked separately)
function Config.GpuWorking(rack: Rack, bay: string): boolean
	local state = rack.Bays[bay]
	return state ~= nil and state.Seated and rack.Patch[bay] ~= nil
end

function Config.RackStatus(rack: Rack): RackStatus
	local status: RackStatus = { Online = false, Text = "", Income = 0, Watts = 0, Capacity = 0 }
	if not rack.Built then
		status.Text = "ASSEMBLE ME"
		return status
	end
	local psu = rack.Bays.Psu
	local psuPart = if psu then partsById[psu.Id] else nil
	status.Capacity = if psuPart and psuPart.Capacity then psuPart.Capacity else 0
	local income = Config.Rack.BaseIncome
	for _, bay in Config.Bays do
		local state = rack.Bays[bay.Id]
		local gpu = if bay.Kind == "Gpu" and state then gpusById[state.Id] else nil
		if gpu and state and state.Seated then
			status.Watts += gpu.Watts
			if rack.Patch[bay.Id] then
				income += gpu.Income
			end
		end
	end
	local switch = rack.Bays.Switch
	if not psu then
		status.Text = "NEEDS PSU"
	elseif not psu.Seated then
		status.Text = "PUSH IN PSU"
	elseif rack.Power < 2 then
		status.Text = "NO POWER"
	elseif status.Watts > status.Capacity then
		status.Text = `OVERLOAD {status.Watts}/{status.Capacity}W`
	elseif not switch then
		status.Text = "NEEDS SWITCH"
	elseif not switch.Seated then
		status.Text = "PUSH IN SWITCH"
	elseif rack.Net < 2 then
		status.Text = "NO NETWORK"
	else
		status.Online = true
		status.Income = income
	end
	return status
end

-- Fixed cable runs along the floor, as plot-local points from the rack's port
-- back to the breaker ("Power") or the network core ("Net"). Used for drawing
-- the cable and for pricing it by length.
local FLOOR_Y = 1.12
function Config.PortPosition(slot: number, portId: string, seated: boolean): Vector3
	local port = portsById[portId]
	local bay = baysById[port.Bay]
	local x, z = Config.SlotPosition(slot)
	return Vector3.new(x + port.X, 5 + bay.Y, z + 1.66 + (if seated then 0 else Config.Build.SlideOut))
end

function Config.CableRoute(kind: string, slot: number): { Vector3 }
	local x, z = Config.SlotPosition(slot)
	local px = x - 1.3
	if kind == "Power" then
		local b = Config.Build.Breaker
		return {
			Vector3.new(px, FLOOR_Y, z + 2.6),
			Vector3.new(1.6, FLOOR_Y, z + 2.6),
			Vector3.new(1.6, FLOOR_Y, b.Z - 5),
			Vector3.new(b.X, FLOOR_Y, b.Z - 5),
			Vector3.new(b.X, FLOOR_Y, b.Z - 1.5),
		}
	end
	local c = Config.Build.Core
	return {
		Vector3.new(px, FLOOR_Y + 0.06, z + 2.15),
		Vector3.new(-0.6, FLOOR_Y + 0.06, z + 2.15),
		Vector3.new(-0.6, FLOOR_Y + 0.06, c.Z - 2.3),
	}
end

function Config.CableCost(kind: string, slot: number): number
	local route = Config.CableRoute(kind, slot)
	local length = 4 -- the drops at each end
	for i = 2, #route do
		length += (route[i] - route[i - 1]).Magnitude
	end
	local perStud = if kind == "Power" then Config.Build.PowerPerStud else Config.Build.NetPerStud
	return math.ceil(length * perStud)
end

-- ── Defense ──────────────────────────────────────────────────────────────

export type Weapon = {
	Tier: number,
	Name: string,
	Cost: number,
	Damage: number,
	FireRate: number, -- shots per second (hold to auto-fire)
	Range: number,
	Splash: number, -- 0 = single target
	Color: Color3,
}

Config.Weapons = {
	{ Tier = 1, Name = "Pistol", Cost = 0, Damage = 25, FireRate = 3, Range = 220, Splash = 0, Color = Color3.fromRGB(230, 230, 230) },
	{ Tier = 2, Name = "SMG", Cost = 600, Damage = 20, FireRate = 9, Range = 200, Splash = 0, Color = Color3.fromRGB(255, 200, 60) },
	{ Tier = 3, Name = "Battle Rifle", Cost = 6000, Damage = 75, FireRate = 5, Range = 260, Splash = 0, Color = Color3.fromRGB(255, 120, 40) },
	{ Tier = 4, Name = "Minigun", Cost = 50000, Damage = 60, FireRate = 18, Range = 220, Splash = 0, Color = Color3.fromRGB(255, 60, 60) },
	{ Tier = 5, Name = "Plasma Cannon", Cost = 400000, Damage = 450, FireRate = 3, Range = 260, Splash = 10, Color = Color3.fromRGB(80, 255, 255) },
} :: { Weapon }

Config.Armor = {
	{ Tier = 1, Name = "T-Shirt", Cost = 0, MaxHealth = 100 },
	{ Tier = 2, Name = "Kevlar Vest", Cost = 400, MaxHealth = 175 },
	{ Tier = 3, Name = "Riot Gear", Cost = 5000, MaxHealth = 300 },
	{ Tier = 4, Name = "Power Armor", Cost = 40000, MaxHealth = 550 },
	{ Tier = 5, Name = "Mech Suit", Cost = 300000, MaxHealth = 1000 },
}

export type GnomeKind = {
	Id: string,
	Name: string,
	Health: number,
	Speed: number,
	Bounty: number,
	Cost: number, -- raid budget points
	UnlockCompute: number, -- shows up once your compute reaches this
	Weight: number, -- how often the raid director picks it
	Scale: number,
	Steals: number, -- GPUs carried off per trip (0 = doesn't steal)
	ShotDamage: number?, -- soldiers and tanks shoot back
	ShotInterval: number?,
	ShotRange: number?,
}

Config.GnomeKinds = {
	{ Id = "Thief", Name = "Gnome Thief", Health = 60, Speed = 15, Bounty = 5, Cost = 1, UnlockCompute = 0, Weight = 6, Scale = 1, Steals = 1 },
	{
		Id = "Soldier", Name = "Gnome Soldier", Health = 130, Speed = 12, Bounty = 15, Cost = 3, UnlockCompute = 25, Weight = 4, Scale = 1.1, Steals = 0,
		ShotDamage = 6, ShotInterval = 1.1, ShotRange = 55,
	},
	{ Id = "Brute", Name = "Gnome Brute", Health = 500, Speed = 10, Bounty = 45, Cost = 8, UnlockCompute = 120, Weight = 2, Scale = 1.7, Steals = 2 },
	{
		Id = "Tank", Name = "Gnome Tank", Health = 2600, Speed = 7, Bounty = 350, Cost = 30, UnlockCompute = 400, Weight = 1, Scale = 1, Steals = 0,
		ShotDamage = 40, ShotInterval = 3.5, ShotRange = 75,
	},
} :: { GnomeKind }

Config.Raid = {
	FirstDelay = 90, -- seconds after you first own a GPU
	Interval = 70, -- calm time between the end of a raid and the next one
	WarningTime = 10, -- "raid incoming" countdown
	MaxAlive = 40,
	SpawnRadius = 175, -- deep in the fog
	EscapeRadius = 200, -- a thief this far out is gone, with your GPU
	Lifetime = 150, -- gnomes give up and leave after this long
	StealTime = 2.5,
	ShellSplash = 9,
	RackHitsToUnplug = 1,
}

-- ── Turrets ──────────────────────────────────────────────────────────────

export type TurretType = {
	Id: string,
	Name: string,
	Key: string, -- hotkey in the defense bar
	Cost: number,
	Health: number,
	Damage: number,
	FireRate: number,
	Range: number,
	Footprint: number, -- square, studs
	Color: Color3,
	Hint: string,
	Cone: number?, -- flamer: half-angle in degrees, hits everything inside
	Chain: number?, -- tesla: extra targets the bolt jumps to
	ChainRange: number?,
	Splash: number?,
	PrefersArmor: boolean?, -- anti-tank: biggest target first
}

Config.TurretTypes = {
	{
		Id = "Sentry", Name = "Sentry Gun", Key = "Z", Cost = 250, Health = 300,
		Damage = 12, FireRate = 5, Range = 55, Footprint = 4, Color = Color3.fromRGB(255, 200, 60),
		Hint = "Fast-firing machine gun. Good all-rounder.",
	},
	{
		Id = "Flamer", Name = "Flame Turret", Key = "X", Cost = 2000, Health = 500,
		Damage = 9, FireRate = 10, Range = 26, Footprint = 4, Color = Color3.fromRGB(255, 120, 30), Cone = 35,
		Hint = "Short-range cone of fire. Melts crowds.",
	},
	{
		Id = "Tesla", Name = "Tesla Coil", Key = "C", Cost = 9000, Health = 400,
		Damage = 90, FireRate = 1.2, Range = 50, Footprint = 4, Color = Color3.fromRGB(90, 220, 255), Chain = 4, ChainRange = 16,
		Hint = "Lightning that chains between gnomes.",
	},
	{
		Id = "AntiTank", Name = "Anti-Tank Gun", Key = "V", Cost = 20000, Health = 900,
		Damage = 1200, FireRate = 0.35, Range = 120, Footprint = 6, Color = Color3.fromRGB(120, 150, 70), Splash = 6, PrefersArmor = true,
		Hint = "Huge slow shells. Targets tanks and brutes first.",
	},
} :: { TurretType }

local turretsById: { [string]: TurretType } = {}
for _, t in Config.TurretTypes do
	turretsById[t.Id] = t
end

-- Hamster wheels and the hamsters that run in them ship in crates.
do
	local kit: Part = { Id = "WheelKit", Name = "Hamster Wheel Kit", Kind = "Wheel", Cost = 0, Color = Color3.fromRGB(255, 140, 40), Spec = "Flat-pack wheel and generator. Needs a hamster." }
	table.insert(Config.Parts, kit)
	partsById[kit.Id] = kit
	for _, hamster in Config.Hamsters do
		local part: Part = { Id = hamster.Id, Name = hamster.Name, Kind = "Hamster", Cost = hamster.Cost, Color = hamster.Color, Capacity = hamster.Watts, Spec = "" }
		table.insert(Config.Parts, part)
		partsById[part.Id] = part
	end
end

-- Turrets ship in crates too: order one, carry it out, set it down.
for _, t in Config.TurretTypes do
	local part: Part = { Id = t.Id, Name = t.Name, Kind = "Turret", Cost = t.Cost, Color = t.Color, Spec = t.Hint }
	table.insert(Config.Parts, part)
	partsById[t.Id] = part
end

function Config.GetTurret(id: any): TurretType?
	if type(id) ~= "string" then
		return nil
	end
	return turretsById[id]
end

Config.Defense = {
	MaxTurrets = 30,
	MaxLevel = 3,
	LevelDamage = { 1, 1.6, 2.5 },
	LevelRange = { 1, 1.1, 1.2 },
	UpgradeCost = { 1, 2 }, -- × base cost, for level 2 and level 3
	SellRefund = 0.5,
	Grid = 2,
	Margin = 60, -- how far outside the rack grid you can build
}

export type TurretRecord = { Type: string, X: number, Z: number, Level: number }

function Config.UpgradeCost(t: TurretType, level: number): number?
	local mult = Config.Defense.UpgradeCost[level]
	return if mult then math.floor(t.Cost * mult) else nil
end

-- How many rack pads are laid out (every occupied row plus one fresh row)
function Config.PadCount(racks: { [string]: any }): number
	local furthest = 0
	for slot in racks do
		furthest = math.max(furthest, tonumber(slot) or 0)
	end
	local rows = math.ceil(furthest / Config.Warehouse.Columns) + 1
	return math.min(rows * Config.Warehouse.Columns, Config.MaxRacks)
end

local function overlaps(ax: number, az: number, ahx: number, ahz: number, bx: number, bz: number, bhx: number, bhz: number): boolean
	return math.abs(ax - bx) < ahx + bhx and math.abs(az - bz) < ahz + bhz
end

-- Why a turret can't go at local (x, z), or nil if it can. Other turrets are
-- checked separately (server: its turret list; client: overlap query).
function Config.TurretBlocked(x: number, z: number, footprint: number, padCount: number): string?
	local w = Config.Warehouse
	local half = footprint / 2
	-- Must stay near the rack grid
	local gridHalfX = (w.Columns / 2) * w.SpacingX
	local rows = math.max(math.ceil(padCount / w.Columns), 1)
	local zFront = 16
	local zBack = w.FirstRowZ - (rows - 1) * w.SpacingZ - 4
	local dx = math.max(math.abs(x) - gridHalfX, 0)
	local dz = math.max(z - zFront, zBack - z, 0)
	if math.sqrt(dx * dx + dz * dz) > Config.Defense.Margin then
		return "Too far from your racks"
	end
	-- Rack pads, including the strip in front where gnomes stand to steal
	for i = 1, padCount do
		local px, pz = Config.SlotPosition(i)
		if overlaps(x, z, half, half, px, pz + 1.5, 3, 4) then
			return "Blocks a rack spot"
		end
	end
	-- Network core and the spawn point
	if overlaps(x, z, half, half, 0, -6, 4.5, 3.5) or overlaps(x, z, half, half, 0, 14, 4, 4) then
		return "Spot is taken"
	end
	-- Hamster wheel pads
	for i = 1, Config.Power.MaxWheels do
		local wx, wz = Config.WheelPosition(i)
		if overlaps(x, z, half, half, wx, wz + 0.5, 3.6, 3.2) then
			return "Blocks a hamster wheel spot"
		end
	end
	-- Delivery pallet, breaker cabinet and the desk
	local depot, breaker, desk = Config.Build.Depot, Config.Build.Breaker, Config.Build.Desk
	if
		overlaps(x, z, half, half, depot.X, depot.Z, 5.5, 4.5)
		or overlaps(x, z, half, half, breaker.X, breaker.Z, 3.5, 3)
		or overlaps(x, z, half, half, desk.X, desk.Z + 1, 4.5, 4.5)
	then
		return "Spot is taken"
	end
	return nil
end

-- Total GPU income: what the gnomes smell.
function Config.ComputePower(racks: { [string]: Rack }): number
	local total = 0
	for _, rack in racks do
		for _, state in rack.Bays do
			local gpu = gpusById[state.Id]
			if gpu then
				total += gpu.Income
			end
		end
	end
	return total
end

function Config.ThreatLevel(compute: number): number
	local level = 0
	for _, kind in Config.GnomeKinds do
		if compute >= kind.UnlockCompute then
			level += 1
		end
	end
	if compute <= 0 then
		return 0
	end
	return level + math.floor(math.log(math.max(compute, 1), 4))
end

function Config.RaidBudget(compute: number): number
	return math.floor(2 + 1.2 * compute ^ 0.62)
end

-- Gnomes get tougher (and pay out more) as your datacenter grows
function Config.GnomeMultiplier(compute: number): number
	return 1 + compute / 500
end

function Config.RackIncome(rack: Rack): number
	return Config.RackStatus(rack).Income
end

-- Whole-datacenter income once the network core's limit is applied.
-- Load is the bandwidth the working GPUs want; base rack income isn't throttled.
function Config.Network(racks: { [string]: Rack }, coreTier: number): (number, number, number)
	local core = Config.CoreTiers[coreTier] or Config.CoreTiers[1]
	local base, load = 0, 0
	for _, rack in racks do
		local income = Config.RackStatus(rack).Income
		if income > 0 then
			base += Config.Rack.BaseIncome
			load += income - Config.Rack.BaseIncome
		end
	end
	local carried = math.min(load, core.Capacity)
	return math.floor(base + carried), load, core.Capacity
end

-- Power the online racks draw, and what the breaker can supply
function Config.Grid(racks: { [string]: Rack }, wheels: { [string]: Wheel }, baseSupply: number): (number, number)
	local draw = 0
	for _, rack in racks do
		local status = Config.RackStatus(rack)
		if status.Online then
			draw += status.Watts
		end
	end
	local supply = baseSupply
	for _, wheel in wheels do
		supply += Config.WheelWatts(wheel)
	end
	return draw, supply
end

export type Economy = { Income: number, Load: number, Capacity: number, Draw: number, Supply: number }

-- Everything at once: a short power supply slows every GPU down, and what's
-- left still has to fit through the network core.
function Config.Economy(racks: { [string]: Rack }, coreTier: number, wheels: { [string]: Wheel }, baseSupply: number): Economy
	local core = Config.CoreTiers[coreTier] or Config.CoreTiers[1]
	local draw, supply = Config.Grid(racks, wheels, baseSupply)
	local base, load = 0, 0
	for _, rack in racks do
		local income = Config.RackStatus(rack).Income
		if income > 0 then
			base += Config.Rack.BaseIncome
			load += income - Config.Rack.BaseIncome
		end
	end
	local powered = if draw > supply then load * supply / draw else load
	return {
		Income = math.floor(base + math.min(powered, core.Capacity)),
		Load = load,
		Capacity = core.Capacity,
		Draw = draw,
		Supply = supply,
	}
end

-- Smallest core that carries this much traffic (for saves from before cores had tiers)
function Config.CoreFor(load: number): number
	for _, core in Config.CoreTiers do
		if core.Capacity >= load then
			return core.Tier
		end
	end
	return #Config.CoreTiers
end

return Config
