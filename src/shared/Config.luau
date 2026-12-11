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
	-- Past here the Matrix has to let you in (see Config.MatrixLevels)
	{ Id = "Quantum", Name = "Quantum Core", Tier = 4, Cost = 14000, Income = 300, Watts = 1000, Color = Color3.fromRGB(60, 240, 230) },
	{ Id = "Lattice", Name = "Neural Lattice", Tier = 5, Cost = 130000, Income = 2000, Watts = 2500, Color = Color3.fromRGB(255, 110, 190) },
	{ Id = "DarkMatter", Name = "Dark Matter Engine", Tier = 6, Cost = 1200000, Income = 14000, Watts = 6000, Color = Color3.fromRGB(110, 70, 220) },
	{ Id = "Shard", Name = "Singularity Shard", Tier = 7, Cost = 12000000, Income = 100000, Watts = 15000, Color = Color3.fromRGB(255, 240, 200) },
	{ Id = "Wormhole", Name = "Wormhole Processor", Tier = 8, Cost = 130000000, Income = 750000, Watts = 40000, Color = Color3.fromRGB(255, 90, 40) },
	{ Id = "Loom", Name = "Spacetime Loom", Tier = 9, Cost = 1500000000, Income = 6000000, Watts = 100000, Color = Color3.fromRGB(120, 200, 255) },
	{ Id = "Kernel", Name = "Reality Kernel", Tier = 10, Cost = 18000000000, Income = 50000000, Watts = 250000, Color = Color3.fromRGB(255, 255, 255) },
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
	Kind: string, -- "Rack", "Psu", "Switch", "Gpu", "Turret", "Wheel", "Hamster", "Weapon" or "Robot"
	Cost: number, -- the rack kit's real price grows with every rack (NextRackCost)
	Color: Color3,
	Spec: string, -- short line for the catalog
	Capacity: number?, -- PSU: watts it can deliver. Hamster: watts it generates
	Watts: number?, -- GPU: watts it draws
	Level: number?, -- Matrix level needed before it can be ordered (nil = from the start)
}

Config.Parts = {
	{ Id = "RackKit", Name = "Rack Kit", Kind = "Rack", Cost = 0, Color = Color3.fromRGB(80, 170, 255), Spec = "Flat-pack rack" },
	{ Id = "Psu1", Name = "PSU 300W", Kind = "Psu", Cost = 15, Capacity = 300, Color = Color3.fromRGB(240, 200, 60), Spec = "Powers 4 Basic GPUs" },
	{ Id = "Psu2", Name = "PSU 800W", Kind = "Psu", Cost = 120, Capacity = 800, Level = 1, Color = Color3.fromRGB(255, 150, 50), Spec = "Powers 4 Pro GPUs" },
	{ Id = "Psu3", Name = "PSU 2000W", Kind = "Psu", Cost = 900, Capacity = 2000, Level = 2, Color = Color3.fromRGB(255, 80, 60), Spec = "Powers 4 Accelerators" },
	{ Id = "Psu4", Name = "PSU 5kW", Kind = "Psu", Cost = 9000, Capacity = 5000, Level = 3, Color = Color3.fromRGB(60, 240, 230), Spec = "Powers 4 Quantum Cores" },
	{ Id = "Psu5", Name = "PSU 12kW", Kind = "Psu", Cost = 80000, Capacity = 12000, Level = 4, Color = Color3.fromRGB(255, 110, 190), Spec = "Powers 4 Neural Lattices" },
	{ Id = "Psu6", Name = "Fusion PSU 30kW", Kind = "Psu", Cost = 700000, Capacity = 30000, Level = 5, Color = Color3.fromRGB(110, 70, 220), Spec = "Powers 4 Dark Matter Engines" },
	{ Id = "Psu7", Name = "Fusion PSU 75kW", Kind = "Psu", Cost = 7000000, Capacity = 75000, Level = 6, Color = Color3.fromRGB(255, 240, 200), Spec = "Powers 4 Singularity Shards" },
	{ Id = "Psu8", Name = "Antimatter PSU 200kW", Kind = "Psu", Cost = 70000000, Capacity = 200000, Level = 7, Color = Color3.fromRGB(255, 90, 40), Spec = "Powers 4 Wormhole Processors" },
	{ Id = "Psu9", Name = "Antimatter PSU 500kW", Kind = "Psu", Cost = 800000000, Capacity = 500000, Level = 8, Color = Color3.fromRGB(120, 200, 255), Spec = "Powers 4 Spacetime Looms" },
	{ Id = "Psu10", Name = "Zero-Point PSU 1.2MW", Kind = "Psu", Cost = 9000000000, Capacity = 1200000, Level = 9, Color = Color3.fromRGB(255, 255, 255), Spec = "Powers 4 Reality Kernels" },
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
		Level = gpu.Tier - 1,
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
	SwapTime = 1.6, -- swapping the part in hand for the one in a bay, cables left alone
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
	{ Id = "Ham4", Name = "Cyber Hamster", Tier = 4, Cost = 28000, Watts = 12000, Color = Color3.fromRGB(150, 160, 175), Spin = 3.6 },
	{ Id = "Ham5", Name = "Nuclear Hamster", Tier = 5, Cost = 300000, Watts = 30000, Color = Color3.fromRGB(120, 255, 90), Spin = 5 },
	{ Id = "Ham6", Name = "Quantum Hamster", Tier = 6, Cost = 2500000, Watts = 75000, Color = Color3.fromRGB(190, 110, 255), Spin = 7 },
	{ Id = "Ham7", Name = "Void Hamster", Tier = 7, Cost = 25000000, Watts = 180000, Color = Color3.fromRGB(70, 40, 120), Spin = 9 },
	{ Id = "Ham8", Name = "Cosmic Hamster", Tier = 8, Cost = 260000000, Watts = 480000, Color = Color3.fromRGB(255, 120, 60), Spin = 11 },
	{ Id = "Ham9", Name = "Chrono Hamster", Tier = 9, Cost = 3000000000, Watts = 1200000, Color = Color3.fromRGB(130, 210, 255), Spin = 14 },
	{ Id = "Ham10", Name = "Hamster Prime", Tier = 10, Cost = 36000000000, Watts = 3000000, Color = Color3.fromRGB(255, 255, 255), Spin = 18 },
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
	MaxWheels = 20, -- each hamster tier powers about a dozen GPUs of its own tier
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

-- Wheel keys are "W1".."W20"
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
-- scaled down to what fits. Saves from before the in-between tiers were added
-- are moved up in DataService (old tier n is tier 2n-1 here).
export type CoreTier = { Tier: number, Name: string, Cost: number, Capacity: number, Level: number }
Config.CoreTiers = {
	{ Tier = 1, Name = "Office Switch", Cost = 0, Capacity = 10, Level = 0 },
	{ Tier = 2, Name = "Managed Switch", Cost = 90, Capacity = 24, Level = 0 },
	{ Tier = 3, Name = "Rack Router", Cost = 200, Capacity = 60, Level = 0 },
	{ Tier = 4, Name = "Edge Router", Cost = 630, Capacity = 150, Level = 0 },
	{ Tier = 5, Name = "Core Router", Cost = 2000, Capacity = 400, Level = 1 },
	{ Tier = 6, Name = "Metro Ring", Cost = 6300, Capacity = 1000, Level = 1 },
	{ Tier = 7, Name = "Fiber Backbone", Cost = 20000, Capacity = 2500, Level = 2 },
	{ Tier = 8, Name = "Optical Fabric", Cost = 55000, Capacity = 7100, Level = 2 },
	{ Tier = 9, Name = "Hyperscale Spine", Cost = 150000, Capacity = 20000, Level = 3 },
	{ Tier = 10, Name = "Exascale Fabric", Cost = 430000, Capacity = 55000, Level = 3 },
	{ Tier = 11, Name = "Planetary Mesh", Cost = 1250000, Capacity = 150000, Level = 4 },
	{ Tier = 12, Name = "Orbital Ring", Cost = 3500000, Capacity = 390000, Level = 4 },
	{ Tier = 13, Name = "Stellar Relay", Cost = 10000000, Capacity = 1000000, Level = 5 },
	{ Tier = 14, Name = "Interstellar Lattice", Cost = 27000000, Capacity = 2800000, Level = 5 },
	{ Tier = 15, Name = "Galactic Trunk", Cost = 75000000, Capacity = 8000000, Level = 6 },
	{ Tier = 16, Name = "Dark Fiber Halo", Cost = 210000000, Capacity = 22000000, Level = 6 },
	{ Tier = 17, Name = "Wormhole Uplink", Cost = 600000000, Capacity = 60000000, Level = 7 },
	{ Tier = 18, Name = "Tachyon Bridge", Cost = 1700000000, Capacity = 170000000, Level = 7 },
	{ Tier = 19, Name = "Spacetime Conduit", Cost = 5000000000, Capacity = 500000000, Level = 8 },
	{ Tier = 20, Name = "Event Weave", Cost = 16000000000, Capacity = 4000000000, Level = 8 },
	{ Tier = 21, Name = "The Source", Cost = 50000000000, Capacity = 1000000000000, Level = 9 },
} :: { CoreTier }

-- ── The Matrix ───────────────────────────────────────────────────────────
-- It owns this place. Feed it money and it lets you build stranger machines:
-- every level unlocks the next tier of GPU, PSU, hamster, core and turret.
export type MatrixLevel = { Level: number, Name: string, Cost: number, Line: string }
Config.MatrixLevels = {
	{ Level = 1, Name = "Initiate", Cost = 300, Line = "It has noticed you." },
	{ Level = 2, Name = "Acolyte", Cost = 5000, Line = "It approves of your racks." },
	{ Level = 3, Name = "Operator", Cost = 80000, Line = "Qubits hum in the walls." },
	{ Level = 4, Name = "Architect", Cost = 1000000, Line = "The warehouse begins to think." },
	{ Level = 5, Name = "Dark Tithe", Cost = 12000000, Line = "Something heavy moves behind the fog." },
	{ Level = 6, Name = "Event Horizon", Cost = 150000000, Line = "Light bends around your servers." },
	{ Level = 7, Name = "Wormhole Charter", Cost = 2000000000, Line = "Your cables now leave the building." },
	{ Level = 8, Name = "Loom of Time", Cost = 15000000000, Line = "Yesterday's income arrives today." },
	{ Level = 9, Name = "Reality Root", Cost = 200000000000, Line = "You compute the room you stand in." },
} :: { MatrixLevel }
-- Prestige: once the Matrix has let you all the way in, you can pay it to
-- reboot reality. Your layer starts over (your skills stay) and you come back
-- wearing one more thing nobody can miss. Every level keeps what came before.
export type PrestigeLevel = {
	Level: number,
	Name: string, -- your title from this level on
	Reward: string,
	Text: string,
	Cost: number,
	Color: Color3, -- title, trail and glow
}
Config.Prestige = {
	{ Level = 1, Name = "Rebooted", Reward = "Nameplate", Text = "A title and a star over your head. One more star for every reboot after it.", Cost = 1e12, Color = Color3.fromRGB(120, 255, 170) },
	{ Level = 2, Name = "Overclocked", Reward = "Data Trail", Text = "A ribbon of light follows where you walk.", Cost = 2e12, Color = Color3.fromRGB(80, 230, 255) },
	{ Level = 3, Name = "Gold Master", Reward = "Gilded Guns", Text = "Every gun you hold is solid gold.", Cost = 3e12, Color = Color3.fromRGB(255, 200, 40) },
	{ Level = 4, Name = "Uptime Saint", Reward = "Halo", Text = "A ring of light turns above your head.", Cost = 4e12, Color = Color3.fromRGB(255, 240, 170) },
	{ Level = 5, Name = "Cluster Lord", Reward = "Orbiting GPUs", Text = "The three best cards ever made circle you wherever you go.", Cost = 5e12, Color = Color3.fromRGB(255, 130, 200) },
	{ Level = 6, Name = "Gnomekeeper", Reward = "Gnome in a Jar", Text = "One of them, kept on your back. It is not happy.", Cost = 6e12, Color = Color3.fromRGB(255, 120, 60) },
	{ Level = 7, Name = "Daemon", Reward = "Code Aura", Text = "The Matrix leaks out of the floor under your feet.", Cost = 7e12, Color = Color3.fromRGB(60, 255, 130) },
	{ Level = 8, Name = "Rack Royalty", Reward = "Crown", Text = "A jewelled crown. The halo moves up to make room.", Cost = 8e12, Color = Color3.fromRGB(190, 120, 255) },
	{ Level = 9, Name = "Wyrmblood", Reward = "Dragon Wings", Text = "Wings off something you shot down. They still beat.", Cost = 9e12, Color = Color3.fromRGB(255, 80, 40) },
	{ Level = 10, Name = "The Matrix Itself", Reward = "Living Code", Text = "Your whole body glows through. There is nothing above this.", Cost = 1e13, Color = Color3.fromRGB(255, 255, 255) },
} :: { PrestigeLevel }
Config.PrestigeRules = {
	Income = 0.5, -- every level: this much more GPU income on your layer, so each run back up is quicker
}
function Config.PrestigeIncome(level: number?): number
	return 1 + (level or 0) * Config.PrestigeRules.Income
end

Config.MatrixSpot = Vector3.new(-12, 0, -6) -- plot-local, floor-standing obelisk
Config.MatrixFeedTime = 0.3 -- seconds per gulp while holding click on it
Config.MatrixFeedShare = 0.04 -- of the level's price per gulp

-- What you can carry on your back at once
Config.Packs = {
	{ Tier = 1, Name = "Bare Hands", Cost = 0, Slots = 1 },
	{ Tier = 2, Name = "Backpack", Cost = 150, Slots = 2 },
	{ Tier = 3, Name = "Pack Frame", Cost = 2500, Slots = 4 },
	{ Tier = 4, Name = "Exo-Frame", Cost = 40000, Slots = 8 },
}

-- How many crates the delivery pallet holds (stacked in layers of 12)
Config.Pallets = {
	{ Tier = 1, Name = "Wooden Pallet", Cost = 0, Slots = 12, Level = 0 },
	{ Tier = 2, Name = "Double Stack", Cost = 3000, Slots = 24, Level = 1 },
	{ Tier = 3, Name = "Loading Bay", Cost = 120000, Slots = 36, Level = 3 },
	{ Tier = 4, Name = "Freight Dock", Cost = 8000000, Slots = 48, Level = 5 },
}

-- How many turrets the gnome-defense paperwork lets you put down
Config.TurretPermits = {
	{ Tier = 1, Name = "Basic Permit", Cost = 0, Max = 30, Level = 0 },
	{ Tier = 2, Name = "Defense Permit", Cost = 15000, Max = 40, Level = 2 },
	{ Tier = 3, Name = "Militia Charter", Cost = 1500000, Max = 50, Level = 4 },
	{ Tier = 4, Name = "Fortress License", Cost = 150000000, Max = 65, Level = 6 },
	{ Tier = 5, Name = "Warzone Writ", Cost = 20000000000, Max = 80, Level = 8 },
}

-- Calling the next raid in early pays part of the income you would have
-- waited out
Config.SkipRaid = {
	Share = 0.5, -- of income × seconds skipped
	MinSeconds = 5, -- nothing to skip once the countdown is this low
}

-- Die too often in one raid and the gnomes win it: the raid ends, whatever
-- they are carrying leaves with them, and they loot some cash on the way out
Config.Rout = {
	Deaths = 3, -- deaths in one raid, for a player alone
	PerExtra = 2, -- more allowed for each extra player on the layer
	Fine = 0.1, -- share of your cash they take
}

-- Seconds after respawning that gnome hits can't hurt you (a visible bubble)
Config.RespawnShield = 30

-- Now and then a skeleton sprints across the warehouse. Nobody knows why.
Config.Skeleton = {
	CheckEvery = 60, -- seconds between rolls
	Chance = 0.04,
	Speed = 48,
}

-- Very rarely, someone is standing far out in the fog, watching. Walk toward
-- them and they are not there any more.
Config.Shadows = {
	CheckEvery = 60, -- seconds between rolls
	Chance = 0.03,
	MinDistance = 150, -- how far out they stand (the fog whites out at 230)
	MaxDistance = 185,
	VanishAt = 105, -- gone once you are this close
	Stay = 120, -- seconds before they leave by themselves
	MaxGroup = 3, -- usually one; sometimes a few stand together
}

-- The trash can beside the pallet: drop a carried part in for this much back
Config.Trash = {
	Spot = Vector3.new(-6.5, 0, 5), -- plot-local, floor-standing
	Refund = 0.5,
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
	Id: string, -- also its crate's part id
	Tier: number, -- place in the list
	Look: number, -- 1-10: which of the original guns it is built like (and sounds like, without a Sound)
	Sound: string?, -- its own firing sound (a name in client/Sfx) and how fast to play it
	SoundSpeed: number?,
	Name: string,
	Cost: number,
	Damage: number,
	FireRate: number, -- shots per second (hold to auto-fire)
	Range: number,
	Splash: number, -- 0 = single target
	Cone: number?, -- scatterguns: half-angle in degrees; every gnome inside it and in range is hit
	Color: Color3,
	Level: number, -- Matrix level needed to buy it
	Hint: string,
}

-- Guns are bought in the Parts Shop and arrive as crates: pick the crate up and
-- the gun is yours for good. Own as many as you like and switch with F.
-- The first ten are the main line, roughly five times stronger each from the
-- Railgun on, like the gnomes they have to stop; the rest trade that raw
-- damage for a cone, a blast or reach.
Config.Weapons = {
	{ Id = "GunPistol", Look = 1, Name = "Pistol", Cost = 0, Damage = 30, FireRate = 3, Range = 220, Splash = 0, Color = Color3.fromRGB(230, 230, 230), Level = 0, Hint = "The one you came in with." },
	{ Id = "GunSmg", Look = 2, Name = "SMG", Cost = 600, Damage = 28, FireRate = 9, Range = 200, Splash = 0, Color = Color3.fromRGB(255, 200, 60), Level = 1, Hint = "Fast and cheap." },
	{ Id = "GunRifle", Look = 3, Name = "Battle Rifle", Cost = 6000, Damage = 110, FireRate = 5, Range = 260, Splash = 0, Color = Color3.fromRGB(255, 120, 40), Level = 2, Hint = "Solid all-rounder." },
	{ Id = "GunMinigun", Look = 4, Name = "Minigun", Cost = 50000, Damage = 100, FireRate = 18, Range = 220, Splash = 0, Color = Color3.fromRGB(255, 60, 60), Level = 3, Hint = "A lot of bullets." },
	{ Id = "GunPlasma", Look = 5, Name = "Plasma Cannon", Cost = 400000, Damage = 900, FireRate = 3, Range = 260, Splash = 10, Color = Color3.fromRGB(80, 255, 255), Level = 4, Hint = "Every shot bursts." },
	{ Id = "GunRail", Look = 6, Name = "Railgun", Cost = 5000000, Damage = 9000, FireRate = 2, Range = 320, Splash = 0, Color = Color3.fromRGB(120, 160, 255), Level = 5, Hint = "Slow, heavy slugs." },
	{ Id = "GunAntimatter", Look = 7, Name = "Antimatter Repeater", Cost = 60000000, Damage = 9000, FireRate = 12, Range = 260, Splash = 0, Color = Color3.fromRGB(255, 90, 220), Level = 6, Hint = "A railgun that doesn't stop." },
	{ Id = "GunSingularity", Look = 8, Name = "Singularity Launcher", Cost = 800000000, Damage = 250000, FireRate = 2.5, Range = 280, Splash = 14, Color = Color3.fromRGB(170, 90, 255), Level = 7, Hint = "Small black holes, wide blast." },
	{ Id = "GunChrono", Look = 9, Name = "Chrono Lance", Cost = 12000000000, Damage = 450000, FireRate = 8, Range = 320, Splash = 0, Color = Color3.fromRGB(130, 220, 255), Level = 8, Hint = "Hits before you fire." },
	{ Id = "GunEraser", Look = 10, Name = "Reality Eraser", Cost = 200000000000, Damage = 6000000, FireRate = 4, Range = 320, Splash = 16, Color = Color3.fromRGB(255, 255, 255), Level = 9, Hint = "What it hits was never there." },
	-- Side arms with a job
	{ Id = "GunShotgun", Sound = "Shotgun", Look = 2, Name = "Shotgun", Cost = 900, Damage = 90, FireRate = 1.6, Range = 50, Splash = 0, Cone = 12, Color = Color3.fromRGB(235, 170, 110), Level = 1, Hint = "Hits every gnome in a short cone." },
	{ Id = "GunGrenade", Sound = "Grenade", Look = 3, Name = "Grenade Launcher", Cost = 8000, Damage = 260, FireRate = 1.3, Range = 180, Splash = 9, Color = Color3.fromRGB(140, 200, 70), Level = 2, Hint = "Lobs a blast into a crowd." },
	{ Id = "GunMarksman", Sound = "Marksman", Look = 3, Name = "Marksman Rifle", Cost = 60000, Damage = 2600, FireRate = 0.8, Range = 420, Splash = 0, Color = Color3.fromRGB(200, 60, 90), Level = 3, Hint = "One big shot from very far away." },
	{ Id = "GunFlak", Sound = "Flak", Look = 4, Name = "Flak Cannon", Cost = 500000, Damage = 800, FireRate = 2.5, Range = 60, Splash = 0, Cone = 14, Color = Color3.fromRGB(255, 150, 90), Level = 4, Hint = "A wall of shrapnel. Short cone." },
	{ Id = "GunRocket", Sound = "Rocket", Look = 5, Name = "Rocket Pod", Cost = 6000000, Damage = 9000, FireRate = 1.5, Range = 240, Splash = 12, Color = Color3.fromRGB(255, 220, 80), Level = 5, Hint = "Rockets. Big blast." },
	{ Id = "GunArc", Sound = "Arc", Look = 7, Name = "Arc Thrower", Cost = 70000000, Damage = 9000, FireRate = 8, Range = 65, Splash = 0, Cone = 18, Color = Color3.fromRGB(90, 200, 255), Level = 6, Hint = "A fan of lightning. Fries whatever is close." },
	{ Id = "GunGauss", Sound = "Gauss", Look = 6, Name = "Gauss Lance", Cost = 900000000, Damage = 1200000, FireRate = 0.7, Range = 450, Splash = 0, Color = Color3.fromRGB(90, 255, 160), Level = 7, Hint = "For the one gnome that has to die now." },
	{ Id = "GunNova", Sound = "Nova", Look = 9, Name = "Nova Scattergun", Cost = 14000000000, Damage = 1000000, FireRate = 2.5, Range = 75, Splash = 0, Cone = 16, Color = Color3.fromRGB(255, 130, 200), Level = 8, Hint = "A cone of small suns." },
} :: { Weapon }

local weaponsById: { [string]: Weapon } = {}
for i, weapon in Config.Weapons do
	weapon.Tier = i
	weaponsById[weapon.Id] = weapon
end

function Config.GetWeapon(id: any): Weapon?
	if type(id) ~= "string" then
		return nil
	end
	return weaponsById[id]
end

Config.Armor = {
	{ Tier = 1, Name = "T-Shirt", Cost = 0, MaxHealth = 100, Level = 0 },
	{ Tier = 2, Name = "Kevlar Vest", Cost = 400, MaxHealth = 175, Level = 1 },
	{ Tier = 3, Name = "Riot Gear", Cost = 5000, MaxHealth = 300, Level = 2 },
	{ Tier = 4, Name = "Power Armor", Cost = 40000, MaxHealth = 550, Level = 3 },
	{ Tier = 5, Name = "Mech Suit", Cost = 300000, MaxHealth = 1000, Level = 4 },
	{ Tier = 6, Name = "Nanoweave Suit", Cost = 4000000, MaxHealth = 2200, Level = 5 },
	{ Tier = 7, Name = "Hardlight Shell", Cost = 50000000, MaxHealth = 5000, Level = 6 },
	{ Tier = 8, Name = "Graviton Plate", Cost = 700000000, MaxHealth = 12000, Level = 7 },
	{ Tier = 9, Name = "Chrono Ward", Cost = 10000000000, MaxHealth = 30000, Level = 8 },
	{ Tier = 10, Name = "Reality Skin", Cost = 150000000000, MaxHealth = 75000, Level = 9 },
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
	Base: string?, -- which of the four original kinds it moves, fights and is rigged like
	Brain: string?, -- behaves like this kind instead of its Base ("Soldier", "Tank", "Grab")
	Burrow: boolean?, -- tunnels in and erupts from the floor next to your racks (or you)
	Grab: number?, -- latches onto you: damage per second until you shake it off
	Splash: number?, -- shell blast radius, for the big guns
	Tint: Color3?, -- special waves repaint the whole gnome
	TintMaterial: Enum.Material?,
	Sparkle: boolean?,
	Blink: number?, -- glitch wave: studs it skips forward every few seconds
	Boss: boolean?, -- never in the rank and file: one leads every few raids
	Summons: string?, -- boss: kind it keeps calling up through the floor (or launches, if it flies)
	Line: string?, -- boss: what it says on arrival
	Flies: number?, -- airborne: studs above the floor it cruises at. Its Base is then one of
	-- "Copter", "Balloon", "Plane", "Airship", "Carrier" or "Dragon", and its Brain "Soldier" (hovers and
	-- shoots), "Tank" (hovers and shells), "Strafe" (gun runs), "Bomber" (flies over and drops) or a thief
	Drops: string?, -- airships: the kind it parachutes in once it is over the racks
	DropCount: number?,
	Breath: number?, -- dragons: half-angle in degrees of the fire it breathes on a pass, instead of bullets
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
	-- Some of them stop bothering with the long walk in
	{ Id = "Mole", Name = "Mole Gnome", Base = "Thief", Burrow = true, Health = 90, Speed = 16, Bounty = 20, Cost = 3, UnlockCompute = 200, Weight = 3, Scale = 0.95, Steals = 1 },
	{ Id = "Clinger", Name = "Gnome Clinger", Base = "Thief", Brain = "Grab", Grab = 6, Health = 110, Speed = 21, Bounty = 30, Cost = 4, UnlockCompute = 700, Weight = 3, Scale = 0.8, Steals = 0 },
	{ Id = "Skater", Name = "Skater Gnome", Base = "Thief", Health = 150, Speed = 34, Bounty = 60, Cost = 5, UnlockCompute = 1200, Weight = 3, Scale = 1, Steals = 1 },
	-- The gnomes notice what you're building and stop sending amateurs
	{ Id = "Raider", Name = "Gnome Raider", Base = "Thief", Health = 400, Speed = 19, Bounty = 300, Cost = 8, UnlockCompute = 2500, Weight = 5, Scale = 1.05, Steals = 2 },
	{
		Id = "Commando", Name = "Gnome Commando", Base = "Soldier", Health = 600, Speed = 16, Bounty = 500, Cost = 12, UnlockCompute = 5000, Weight = 4, Scale = 1.2, Steals = 0,
		ShotDamage = 25, ShotInterval = 0.7, ShotRange = 65,
	},
	{ Id = "Exo", Name = "Exo-Gnome", Base = "Brute", Health = 3000, Speed = 12, Bounty = 8000, Cost = 30, UnlockCompute = 20000, Weight = 2, Scale = 2.1, Steals = 3 },
	{
		Id = "Siege", Name = "Siege Tank", Base = "Tank", Health = 18000, Speed = 7, Bounty = 120000, Cost = 80, UnlockCompute = 120000, Weight = 1, Scale = 1.3, Steals = 0,
		ShotDamage = 250, ShotInterval = 3.5, ShotRange = 85,
	},
	-- The gnome war machine: suits, guns the size of a house, things that walk
	{
		Id = "Suit", Name = "Power Suit Gnome", Base = "Soldier", Health = 9000, Speed = 13, Bounty = 40000, Cost = 35, UnlockCompute = 45000, Weight = 3, Scale = 1.7, Steals = 0,
		ShotDamage = 60, ShotInterval = 0.35, ShotRange = 75,
	},
	{
		Id = "Howitzer", Name = "Gnome Howitzer", Base = "Tank", Health = 12000, Speed = 5, Bounty = 150000, Cost = 70, UnlockCompute = 80000, Weight = 1, Scale = 1.15, Steals = 0,
		ShotDamage = 600, ShotInterval = 6, ShotRange = 230, Splash = 14,
	},
	{
		Id = "Mech", Name = "Gnome Mech", Base = "Brute", Brain = "Soldier", Health = 45000, Speed = 9, Bounty = 400000, Cost = 90, UnlockCompute = 250000, Weight = 1.5, Scale = 3, Steals = 0,
		ShotDamage = 180, ShotInterval = 0.5, ShotRange = 90,
	},
	{
		Id = "Cruiser", Name = "Land Cruiser", Base = "Tank", Health = 140000, Speed = 5, Bounty = 1500000, Cost = 150, UnlockCompute = 500000, Weight = 0.7, Scale = 2.1, Steals = 0,
		ShotDamage = 900, ShotInterval = 2.2, ShotRange = 120, Splash = 12,
	},
	-- ...and then something else answers the call
	{ Id = "Grasper", Name = "Grave Grasper", Base = "Thief", Brain = "Grab", Burrow = true, Grab = 900, Health = 6000, Speed = 24, Bounty = 90000, Cost = 18, UnlockCompute = 1200000, Weight = 3, Scale = 1, Steals = 0 },
	{ Id = "Imp", Name = "Imp", Base = "Thief", Health = 3500, Speed = 25, Bounty = 60000, Cost = 15, UnlockCompute = 800000, Weight = 5, Scale = 0.85, Steals = 2 },
	{
		Id = "Cultist", Name = "Hellfire Cultist", Base = "Soldier", Health = 10000, Speed = 14, Bounty = 150000, Cost = 20, UnlockCompute = 2000000, Weight = 4, Scale = 1.25, Steals = 0,
		ShotDamage = 400, ShotInterval = 1.1, ShotRange = 70,
	},
	{ Id = "Fiend", Name = "Pit Fiend", Base = "Brute", Health = 100000, Speed = 13, Bounty = 3000000, Cost = 50, UnlockCompute = 8000000, Weight = 2, Scale = 2.5, Steals = 4 },
	{
		Id = "HellEngine", Name = "Hell Engine", Base = "Tank", Health = 850000, Speed = 8, Bounty = 40000000, Cost = 100, UnlockCompute = 50000000, Weight = 1, Scale = 1.45, Steals = 0,
		ShotDamage = 2500, ShotInterval = 3, ShotRange = 95,
	},
	{ Id = "Archdemon", Name = "Gnome Archdemon", Base = "Brute", Health = 5500000, Speed = 11, Bounty = 800000000, Cost = 200, UnlockCompute = 400000000, Weight = 0.6, Scale = 3.6, Steals = 6 },
	-- They take to the air. Flyers come as a raid's air wing (see Config.Air): flamers and
	-- thumpers can't reach them, and what you shoot down falls on whatever is underneath.
	{
		Id = "Gyro", Name = "Gnome Gyrocopter", Base = "Copter", Brain = "Soldier", Flies = 11, Health = 100, Speed = 18, Bounty = 25, Cost = 4, UnlockCompute = 300, Weight = 4, Scale = 1, Steals = 0,
		ShotDamage = 4, ShotInterval = 0.9, ShotRange = 50,
	},
	{ Id = "Balloon", Name = "Balloon Thief", Base = "Balloon", Flies = 14, Health = 260, Speed = 9, Bounty = 50, Cost = 5, UnlockCompute = 900, Weight = 3, Scale = 1, Steals = 1 },
	{
		Id = "Biplane", Name = "Gnome Biplane", Base = "Plane", Brain = "Strafe", Flies = 16, Health = 300, Speed = 38, Bounty = 110, Cost = 7, UnlockCompute = 1800, Weight = 3, Scale = 1, Steals = 0,
		ShotDamage = 7, ShotInterval = 0.2, ShotRange = 60,
	},
	{
		Id = "Bomber", Name = "Gnome Bomber", Base = "Plane", Brain = "Bomber", Flies = 18, Health = 1800, Speed = 28, Bounty = 900, Cost = 18, UnlockCompute = 7000, Weight = 2, Scale = 1.6, Steals = 0,
		ShotDamage = 90, ShotInterval = 1.2, Splash = 9,
	},
	{
		Id = "Zeppelin", Name = "War Zeppelin", Base = "Airship", Brain = "Tank", Flies = 18, Health = 10000, Speed = 6, Bounty = 30000, Cost = 60, UnlockCompute = 30000, Weight = 1, Scale = 1, Steals = 0,
		ShotDamage = 160, ShotInterval = 3, ShotRange = 80, Splash = 9, Drops = "Commando", DropCount = 3,
	},
	{
		Id = "Gunship", Name = "Gnome Gunship", Base = "Copter", Brain = "Soldier", Flies = 13, Health = 7000, Speed = 16, Bounty = 45000, Cost = 35, UnlockCompute = 60000, Weight = 2.5, Scale = 1.8, Steals = 0,
		ShotDamage = 50, ShotInterval = 0.3, ShotRange = 75,
	},
	{
		Id = "Jet", Name = "Gnome Jet", Base = "Plane", Brain = "Strafe", Flies = 19, Health = 14000, Speed = 62, Bounty = 150000, Cost = 40, UnlockCompute = 180000, Weight = 2.5, Scale = 1.25, Steals = 0,
		ShotDamage = 110, ShotInterval = 0.12, ShotRange = 80,
	},
	{
		Id = "Dreadnought", Name = "Sky Dreadnought", Base = "Airship", Brain = "Tank", Flies = 18, Health = 110000, Speed = 5, Bounty = 1200000, Cost = 90, UnlockCompute = 400000, Weight = 0.7, Scale = 1.3, Steals = 0,
		ShotDamage = 800, ShotInterval = 2.4, ShotRange = 110, Splash = 12, Drops = "Suit", DropCount = 3,
	},
	-- ...and what comes up from below has wings of its own
	{
		Id = "Drake", Name = "Cinder Drake", Base = "Dragon", Brain = "Strafe", Flies = 14, Health = 9000, Speed = 46, Bounty = 130000, Cost = 20, UnlockCompute = 1500000, Weight = 4, Scale = 1, Steals = 0,
		ShotDamage = 400, ShotInterval = 0.25, ShotRange = 42, Breath = 24,
	},
	{ Id = "Lantern", Name = "Soul Lantern", Base = "Balloon", Flies = 14, Health = 30000, Speed = 13, Bounty = 500000, Cost = 25, UnlockCompute = 4000000, Weight = 3, Scale = 1.15, Steals = 3 },
	{
		Id = "Wyrm", Name = "Magma Wyrm", Base = "Dragon", Brain = "Bomber", Flies = 17, Health = 320000, Speed = 30, Bounty = 12000000, Cost = 70, UnlockCompute = 20000000, Weight = 1.5, Scale = 1.9, Steals = 0,
		ShotDamage = 3000, ShotInterval = 1, Splash = 11,
	},
	{
		Id = "Ark", Name = "Abyssal Ark", Base = "Airship", Brain = "Tank", Flies = 18, Health = 3000000, Speed = 6, Bounty = 350000000, Cost = 110, UnlockCompute = 150000000, Weight = 0.6, Scale = 1.4, Steals = 0,
		ShotDamage = 6000, ShotInterval = 2.2, ShotRange = 110, Splash = 13, Drops = "Fiend", DropCount = 2,
	},
	-- Bosses. One leads every few raids; the strongest your compute has earned.
	{
		Id = "Grimbold", Name = "Grimbold the Rack-Reaper", Boss = true, Base = "Brute", Health = 6000, Speed = 9, Bounty = 2500, Cost = 0, UnlockCompute = 150, Weight = 0, Scale = 3, Steals = 4,
		Summons = "Mole", Line = "YOUR RACKS LOOK HEAVY. LET ME HELP.",
	},
	{
		Id = "Krumpus", Name = "Generalissimo Krumpus Ironbeard", Boss = true, Base = "Tank", Health = 45000, Speed = 6, Bounty = 400000, Cost = 0, UnlockCompute = 10000, Weight = 0, Scale = 1.9, Steals = 0,
		ShotDamage = 220, ShotInterval = 1.6, ShotRange = 120, Splash = 11, Summons = "Commando", Line = "FORWARD! EVERY CARD IN THIS BUILDING IS REQUISITIONED.",
	},
	{
		Id = "Skullwrench", Name = "Dr. Vexnik Skullwrench, Tyrant of Iron", Boss = true, Base = "Brute", Brain = "Soldier", Health = 200000, Speed = 9, Bounty = 12000000, Cost = 0, UnlockCompute = 300000, Weight = 0, Scale = 4.6, Steals = 0,
		ShotDamage = 350, ShotInterval = 0.5, ShotRange = 110, Summons = "Suit", Line = "I BUILT THIS TO KILL YOU SPECIFICALLY.",
	},
	{
		Id = "Malgrim", Name = "Malgrim, Devourer of Uptime", Boss = true, Base = "Brute", Health = 2500000, Speed = 12, Bounty = 600000000, Cost = 0, UnlockCompute = 10000000, Weight = 0, Scale = 4.8, Steals = 8,
		Summons = "Grasper", Line = "NINETY-NINE POINT NINE PERCENT. I AM THE REST.",
	},
	{
		Id = "Zargothrax", Name = "Zargothrax the Unpatched, Gnome King Below", Boss = true, Base = "Brute", Burrow = true, Health = 35000000, Speed = 11, Bounty = 30000000000, Cost = 0, UnlockCompute = 600000000, Weight = 0, Scale = 6, Steals = 10,
		Summons = "Archdemon", Line = "THE FLOOR WAS NEVER YOURS.",
	},
	-- Bosses that never land: an ace, a flying carrier and the last server dragon
	{
		Id = "Baron", Name = "The Crimson Baron", Boss = true, Base = "Plane", Brain = "Strafe", Flies = 17, Health = 14000, Speed = 44, Bounty = 80000, Cost = 0, UnlockCompute = 3000, Weight = 0, Scale = 1.9, Steals = 0,
		ShotDamage = 14, ShotInterval = 0.12, ShotRange = 75, Summons = "Gyro", Line = "TALLY-HO! YOUR CEILING IS MY SKY.",
	},
	{
		Id = "Carrier", Name = "The Unscheduled Downtime, Flagship of Admiral Bolgrim", Boss = true, Base = "Carrier", Brain = "Tank", Flies = 17, Health = 700000, Speed = 4, Bounty = 70000000, Cost = 0, UnlockCompute = 1000000, Weight = 0, Scale = 1, Steals = 0,
		ShotDamage = 1100, ShotInterval = 1.4, ShotRange = 130, Splash = 12, Summons = "Jet", Drops = "Mech", DropCount = 2, Line = "ALL WINGS, LAUNCH. LEAVE THEM THE CABLES.",
	},
	{
		Id = "Ignarax", Name = "Ignarax the Thermal Throttler, Last Server Dragon", Boss = true, Base = "Dragon", Brain = "Strafe", Flies = 17, Health = 10000000, Speed = 34, Bounty = 4000000000, Cost = 0, UnlockCompute = 80000000, Weight = 0, Scale = 3.4, Steals = 0,
		ShotDamage = 1200, ShotInterval = 0.25, ShotRange = 70, Breath = 26, Summons = "Drake", Line = "I HAVE SLEPT UNDER WARMER RACKS THAN THESE.",
	},
} :: { GnomeKind }

function Config.GnomeBase(kind: GnomeKind): string
	return kind.Base or kind.Id
end
-- What it does once it's in: "Thief", "Soldier", "Tank" or "Grab"
function Config.GnomeBrain(kind: GnomeKind): string
	if kind.Brain then
		return kind.Brain
	elseif kind.Steals > 0 then
		return "Thief"
	end
	return Config.GnomeBase(kind)
end
Config.RaidKinds = 6 -- a raid is drawn from the newest few kinds you've attracted
-- The air wing: once anything that flies has noticed you, part of every raid's
-- budget is spent on flyers instead of the column on the ground
Config.Air = {
	Share = 0.3, -- of the raid budget
	Kinds = 3, -- drawn from the newest few flyers
	MaxAlive = 12,
	DropBounty = 0.25, -- paratroopers pay this much of their usual bounty
	Clip = 3, -- on the ground: anything with a body radius past this walks through racks and furniture
}
Config.Boss = {
	Every = 4, -- a boss leads every Nth raid
	SummonEvery = 9, -- seconds between calling up reinforcements
	SummonCount = 2,
	MaxSummoned = 10, -- alive at once
}
-- Special waves: now and then a raid comes with a twist and its own weather.
-- Multipliers apply to every gnome in the raid (bosses included). The look of
-- each one (light, fog, particles) is in client/WaveFx.
export type Wave = {
	Id: string,
	Name: string,
	Line: string, -- shown under the title when it starts
	Health: number?,
	Speed: number?,
	Bounty: number?,
	Budget: number?, -- how many gnomes come
	Scale: number?,
	Lifetime: number?, -- how long before they give up and leave
	AllBurrow: boolean?,
	AirShare: number?, -- how much of the raid flies (instead of Config.Air.Share)
	Blink: number?,
	TurretRate: number?, -- your turrets' fire rate
	TurretRange: number?,
	Tint: Color3?,
	TintMaterial: Enum.Material?,
	Sparkle: boolean?,
}
Config.Waves = {
	{
		Id = "BloodMoon", Name = "BLOOD MOON", Line = "They are stronger tonight, and worth twice as much.",
		Health = 1.6, Speed = 1.25, Bounty = 2, Tint = Color3.fromRGB(150, 10, 20),
	},
	{
		Id = "Blackout", Name = "BLACKOUT", Line = "The lights are out. Your turrets can barely see.",
		TurretRate = 0.6, TurretRange = 0.7, Bounty = 1.5, Tint = Color3.fromRGB(10, 10, 14),
	},
	{
		Id = "GoldRush", Name = "GOLD RUSH", Line = "Solid gold gnomes. Fast, and they won't stay long.",
		Health = 0.8, Speed = 1.5, Bounty = 5, Lifetime = 0.35, Tint = Color3.fromRGB(255, 200, 40), TintMaterial = Enum.Material.Metal, Sparkle = true,
	},
	{
		Id = "Swarm", Name = "THE SWARM", Line = "Half the size. Three times as many.",
		Health = 0.4, Speed = 1.3, Bounty = 0.45, Budget = 3, Scale = 0.55, Tint = Color3.fromRGB(120, 200, 60),
	},
	{
		Id = "Titans", Name = "TITAN MARCH", Line = "Only a few of them. You will feel each one arrive.",
		Health = 5, Speed = 0.8, Bounty = 4, Budget = 0.35, Scale = 1.9,
	},
	{
		Id = "Undermined", Name = "UNDERMINED", Line = "None of them are walking in. Watch the floor.",
		AllBurrow = true, Bounty = 1.5, Tint = Color3.fromRGB(110, 80, 50),
	},
	{
		Id = "Glitch", Name = "MATRIX GLITCH", Line = "Th3y ar3 n0t wh3r3 th3y w3r3.",
		Blink = 11, Health = 0.8, Bounty = 2, Tint = Color3.fromRGB(60, 255, 130), TintMaterial = Enum.Material.ForceField,
	},
	{
		Id = "AirRaid", Name = "AIR RAID", Line = "Nothing is walking in tonight. Look up.",
		AirShare = 1, Budget = 1.2, Bounty = 1.5,
	},
} :: { Wave }
-- The weather is rolled for the whole server: while a special wave is up,
-- every floor's raids are that wave.
Config.WaveRules = {
	Every = 120, -- seconds between rolls
	Chance = 0.55, -- that a roll brings a special wave
	MaxDry = 2, -- after this many clear rolls in a row, the next one always brings a wave
	FirstRaid = 3, -- a floor's first raids are always ordinary
}

-- The elevator between floors. Each datacenter is a floor; co-op partners share one.
Config.Elevator = {
	Spot = Vector3.new(-34, 0, 26), -- on every floor, off to the side of the deliveries
	Reach = 12,
	RideSeconds = 9,
	MaxCrew = 4, -- players on one layer
	AskSeconds = 30, -- how long a request to join waits for the host
}

-- Difficulty is chosen per layer, between raids (the toggle on the raid panel).
-- Normal plays the numbers in this file as written; Easy softens the raids and
-- pays less for it.
export type Difficulty = {
	Id: string,
	Name: string,
	Income: number, -- × GPU income
	Bounty: number, -- × cash per dead gnome
	GunDamage: number, -- × your gun
	GnomeGrowth: number, -- how fast gnome health climbs with compute (see GnomeMultiplier)
	EnemyDamage: number, -- × every gnome shot, shell and grab
	MaxHitShare: number, -- most of your max health one hit can take
	GrabShare: number, -- most of your max health a clinger drains per second
	WaveOdds: number, -- chance a raid takes on the special wave hanging over the server
	WaveHealth: number, -- how much of a special wave's health boost applies
	Interval: number, -- calm seconds between raids
	FirstDelay: number,
	Warning: number,
	CoopHealth: number, -- × the per-player toughness bonus
	RoutPerExtra: number, -- deaths allowed per extra player before a rout
}
Config.Difficulty = {
	Normal = {
		Id = "Normal", Name = "NORMAL", Income = 1, Bounty = 1, GunDamage = 1, GnomeGrowth = 4, EnemyDamage = 1,
		MaxHitShare = 1, GrabShare = 1, WaveOdds = 1, WaveHealth = 1, Interval = 70, FirstDelay = 90, Warning = 10,
		CoopHealth = 1, RoutPerExtra = 2,
	},
	Easy = {
		Id = "Easy", Name = "EASY", Income = 0.6, Bounty = 0.6, GunDamage = 2, GnomeGrowth = 1.5, EnemyDamage = 0.6,
		MaxHitShare = 0.3, GrabShare = 0.08, WaveOdds = 0.4, WaveHealth = 0.5, Interval = 120, FirstDelay = 120, Warning = 15,
		CoopHealth = 0.5, RoutPerExtra = 3,
	},
} :: { [string]: Difficulty }
function Config.GetDifficulty(easy: boolean?): Difficulty
	return if easy then Config.Difficulty.Easy else Config.Difficulty.Normal
end

-- Raids grow with the crew on a layer: every player past the first adds this much
Config.Coop = {
	Budget = 0.5, -- more gnomes (x1.5 for two, x2.5 for four)
	Health = 0.2, -- tougher gnomes (x1.2 for two, x1.6 for four)
	Bounty = 0.2, -- each gnome pays as much more as it is tougher
}

export type CoopScale = { Crew: number, Budget: number, Health: number, Bounty: number }
function Config.CoopScale(crew: number, difficulty: Difficulty?): CoopScale
	local extra = math.max(crew - 1, 0)
	local d = difficulty or Config.Difficulty.Normal
	return {
		Crew = math.max(crew, 1),
		Budget = 1 + extra * Config.Coop.Budget,
		Health = 1 + extra * Config.Coop.Health * d.CoopHealth,
		Bounty = 1 + extra * Config.Coop.Bounty * d.CoopHealth,
	}
end

function Config.GetWave(id: any): Wave?
	for _, wave in Config.Waves do
		if wave.Id == id then
			return wave
		end
	end
	return nil
end

-- Mr. Nil, who sells next-level crates cheap while the gnomes are away
Config.Broker = {
	CheckEvery = 50, -- seconds between rolls while it's calm
	Chance = 0.3, -- that he turns up on a roll
	Stay = 90, -- seconds before he's gone again
	Spot = Vector3.new(-24, 0, 14), -- beside the delivery pallet
	Reach = 12,
	Offers = 3, -- different things in the case
	MaxGpus = 3, -- of any one GPU
	MaxOther = 2, -- of any one PSU, hamster or turret
	MinDiscount = 0.35,
	MaxDiscount = 0.6,
	Kinds = { Gpu = true, Psu = true, Hamster = true, Turret = true } :: { [string]: boolean },
}
Config.Burrow = {
	Warning = 1.8, -- seconds of cracking floor before the gnome is out
	MinRadius = 10, -- how close to the middle of the racks they come up
	MaxRadius = 26,
}
Config.Grab = {
	Reach = 3.5,
	Slow = 0.45, -- your walk speed with one on your back
	Jumps = 3, -- jumps to shake one off
	Stun = 2.5, -- seconds it lies there afterwards
}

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
	Watts: number, -- power it draws once it's cabled to the breaker
	Color: Color3,
	Hint: string,
	Cone: number?, -- flamer: half-angle in degrees, hits everything inside
	Chain: number?, -- tesla: extra targets the bolt jumps to
	ChainRange: number?,
	Splash: number?,
	PrefersArmor: boolean?, -- anti-tank: biggest target first
	Base: string?, -- which of the original turrets it is built and fires like
	Body: Color3?, -- plating colour for the later models
	Level: number?, -- Matrix level needed (defaults to its place in the first ten)
	NoBurrow: boolean?, -- thumper: gnomes can't tunnel up inside its range
	Taunt: boolean?, -- decoy: gnome guns go for it before anything else in reach
	Slow: number?, -- cryo: walk speed multiplier for every gnome in range
	AntiAir: number?, -- flak: goes for flyers first and hits them this many times harder
}

Config.TurretTypes = {
	{
		Id = "Sentry", Watts = 50, Name = "Sentry Gun", Key = "Z", Cost = 250, Health = 300,
		Damage = 12, FireRate = 5, Range = 55, Footprint = 4, Color = Color3.fromRGB(255, 200, 60),
		Hint = "Fast-firing machine gun. Good all-rounder.",
	},
	{
		Id = "Flamer", Watts = 150, Name = "Flame Turret", Key = "X", Cost = 2000, Health = 500,
		Damage = 9, FireRate = 10, Range = 26, Footprint = 4, Color = Color3.fromRGB(255, 120, 30), Cone = 35,
		Hint = "Short-range cone of fire. Melts crowds.",
	},
	{
		Id = "Tesla", Watts = 500, Name = "Tesla Coil", Key = "C", Cost = 9000, Health = 400,
		Damage = 90, FireRate = 1.2, Range = 50, Footprint = 4, Color = Color3.fromRGB(90, 220, 255), Chain = 4, ChainRange = 16,
		Hint = "Lightning that chains between gnomes.",
	},
	{
		Id = "AntiTank", Watts = 300, Name = "Anti-Tank Gun", Key = "V", Cost = 20000, Health = 900,
		Damage = 1200, FireRate = 0.35, Range = 120, Footprint = 6, Color = Color3.fromRGB(120, 150, 70), Splash = 6, PrefersArmor = true,
		Hint = "Huge slow shells. Targets tanks and brutes first.",
	},
	{
		Id = "PlasmaSentry", Watts = 2000, Name = "Plasma Sentry", Base = "Sentry", Key = "", Cost = 350000, Health = 3000,
		Damage = 250, FireRate = 5, Range = 65, Footprint = 4, Color = Color3.fromRGB(80, 255, 255), Body = Color3.fromRGB(60, 80, 110),
		Hint = "Sentry gun rebuilt around a plasma cell.",
	},
	{
		Id = "Rail", Watts = 6000, Name = "Rail Turret", Base = "AntiTank", Key = "", Cost = 5000000, Health = 6000,
		Damage = 40000, FireRate = 0.3, Range = 150, Footprint = 6, Color = Color3.fromRGB(120, 160, 255), Body = Color3.fromRGB(50, 60, 95), Splash = 4, PrefersArmor = true,
		Hint = "One slug, one very large hole. Biggest target first.",
	},
	{
		Id = "Solar", Watts = 15000, Name = "Solar Flamer", Base = "Flamer", Key = "", Cost = 60000000, Health = 12000,
		Damage = 2500, FireRate = 10, Range = 34, Footprint = 4, Color = Color3.fromRGB(255, 230, 120), Body = Color3.fromRGB(120, 90, 40), Cone = 40,
		Hint = "A cone of sunlight. Nothing small survives it.",
	},
	{
		Id = "Storm", Watts = 40000, Name = "Storm Coil", Base = "Tesla", Key = "", Cost = 800000000, Health = 25000,
		Damage = 120000, FireRate = 1.5, Range = 60, Footprint = 4, Color = Color3.fromRGB(190, 120, 255), Body = Color3.fromRGB(70, 50, 110), Chain = 6, ChainRange = 20,
		Hint = "Chained lightning with a weather system behind it.",
	},
	{
		Id = "Mortar", Watts = 100000, Name = "Singularity Mortar", Base = "AntiTank", Key = "", Cost = 12000000000, Health = 60000,
		Damage = 4000000, FireRate = 0.3, Range = 160, Footprint = 6, Color = Color3.fromRGB(170, 90, 255), Body = Color3.fromRGB(30, 20, 45), Splash = 14, PrefersArmor = true,
		Hint = "Lobs a small black hole. Everything nearby goes with it.",
	},
	{
		Id = "Chrono", Watts = 250000, Name = "Chrono Sentry", Base = "Sentry", Key = "", Cost = 200000000000, Health = 150000,
		Damage = 500000, FireRate = 8, Range = 90, Footprint = 4, Color = Color3.fromRGB(255, 255, 255), Body = Color3.fromRGB(200, 205, 215),
		Hint = "Fires before it aims. The gnomes were already hit.",
	},
	-- Answers to the gnome war machine
	{
		Id = "Thumper", Name = "Seismic Thumper", Key = "", Cost = 1800, Health = 500, Level = 1,
		Damage = 22, FireRate = 0.6, Range = 24, Footprint = 4, Watts = 250, Color = Color3.fromRGB(255, 200, 60), NoBurrow = true,
		Hint = "Pounds the floor. Hurts everything nearby and nothing can tunnel up inside its ring.",
	},
	{
		Id = "LongTom", Name = "Long Tom Counter-Battery", Base = "AntiTank", Key = "", Cost = 1500000, Health = 5000, Level = 5,
		Damage = 14000, FireRate = 0.25, Range = 280, Footprint = 8, Watts = 5000, Color = Color3.fromRGB(255, 170, 60), Body = Color3.fromRGB(80, 78, 60), Splash = 8, PrefersArmor = true,
		Hint = "Out-ranges howitzers. Shells whatever is biggest, wherever it is.",
	},
	{
		Id = "Quake", Name = "Tectonic Hammer", Base = "Thumper", Key = "", Cost = 40000000, Health = 20000, Level = 6,
		Damage = 9000, FireRate = 0.6, Range = 40, Footprint = 4, Watts = 15000, Color = Color3.fromRGB(255, 110, 40), Body = Color3.fromRGB(90, 40, 30), NoBurrow = true,
		Hint = "A thumper that registers on instruments elsewhere. Seals a very wide ring.",
	},
	{
		Id = "Orbital", Name = "Orbital Uplink", Key = "", Cost = 300000000, Health = 15000, Level = 7,
		Damage = 2500000, FireRate = 0.14, Range = 400, Footprint = 6, Watts = 60000, Color = Color3.fromRGB(120, 220, 255), Splash = 10, PrefersArmor = true,
		Hint = "Points at the worst thing on the floor. Something overhead does the rest.",
	},
	{
		Id = "Judgement", Name = "Judgement Array", Base = "Orbital", Key = "", Cost = 90000000000, Health = 120000, Level = 9,
		Damage = 120000000, FireRate = 0.2, Range = 500, Footprint = 6, Watts = 400000, Color = Color3.fromRGB(255, 255, 255), Body = Color3.fromRGB(215, 215, 225), Splash = 14, PrefersArmor = true,
		Hint = "For bosses. There is no smaller setting.",
	},
	-- Answers to the air wing: they shoot at whatever flies first, and hit it three times as hard
	{
		Id = "Flak", Name = "Flak Tower", Base = "Sentry", Key = "", Cost = 12000, Health = 700, Level = 2,
		Damage = 20, FireRate = 6, Range = 85, Footprint = 4, Watts = 350, Color = Color3.fromRGB(255, 220, 120), Body = Color3.fromRGB(70, 80, 60), AntiAir = 3,
		Hint = "Fills the air with shrapnel. Shoots flyers first, for triple damage.",
	},
	{
		Id = "Sam", Name = "Skyhammer Battery", Base = "AntiTank", Key = "", Cost = 4000000, Health = 6000, Level = 5,
		Damage = 9000, FireRate = 0.8, Range = 140, Footprint = 6, Watts = 6000, Color = Color3.fromRGB(255, 120, 90), Body = Color3.fromRGB(225, 228, 235), Splash = 7, AntiAir = 3,
		Hint = "Missiles for zeppelins and anything else that thinks it is out of reach.",
	},
	{
		Id = "Starfall", Name = "Starfall Lance", Base = "Sentry", Key = "", Cost = 9000000000, Health = 60000, Level = 8,
		Damage = 250000, FireRate = 4, Range = 170, Footprint = 4, Watts = 120000, Color = Color3.fromRGB(190, 255, 250), Body = Color3.fromRGB(40, 50, 70), AntiAir = 3,
		Hint = "Nothing has flown over one twice. Dragons included.",
	},
	-- Things that don't shoot: decoys soak up gnome fire, cryo slows the column down
	{
		Id = "Decoy", Name = "Decoy Rack", Key = "", Cost = 1500, Health = 6000, Level = 1,
		Damage = 0, FireRate = 1, Range = 0, Footprint = 4, Watts = 20, Color = Color3.fromRGB(80, 210, 120), Taunt = true,
		Hint = "A fake server full of blinking lights. Gnome guns shoot it instead of you and your turrets.",
	},
	{
		Id = "Cryo", Name = "Cryo Emitter", Base = "Tesla", Key = "", Cost = 30000, Health = 800, Level = 3,
		Damage = 30, FireRate = 1, Range = 38, Footprint = 4, Watts = 400, Color = Color3.fromRGB(150, 225, 255), Body = Color3.fromRGB(70, 100, 130), Slow = 0.55,
		Hint = "Pulses cold. Every gnome in its ring walks at about half speed.",
	},
	{
		Id = "Bulwark", Name = "Hardlight Bulwark", Base = "Decoy", Key = "", Cost = 2000000, Health = 120000, Level = 5,
		Damage = 0, FireRate = 1, Range = 0, Footprint = 4, Watts = 3000, Color = Color3.fromRGB(120, 160, 255), Body = Color3.fromRGB(50, 60, 95), Taunt = true,
		Hint = "A decoy behind a wall of hard light. Takes a tank column's worth of shells.",
	},
	{
		Id = "Zero", Name = "Absolute Zero", Base = "Tesla", Key = "", Cost = 400000000, Health = 20000, Level = 7,
		Damage = 40000, FireRate = 1, Range = 55, Footprint = 4, Watts = 50000, Color = Color3.fromRGB(215, 245, 255), Body = Color3.fromRGB(40, 60, 90), Slow = 0.35,
		Hint = "The air around it stops. Gnomes in its ring crawl.",
	},
	{
		Id = "Aegis", Name = "Aegis Monolith", Base = "Decoy", Key = "", Cost = 5000000000, Health = 2500000, Level = 8,
		Damage = 0, FireRate = 1, Range = 0, Footprint = 4, Watts = 60000, Color = Color3.fromRGB(255, 255, 255), Body = Color3.fromRGB(200, 205, 215), Taunt = true,
		Hint = "Everything with a gun aims at it. It does not seem to mind.",
	},
} :: { TurretType }

function Config.TurretBase(t: TurretType): string
	return t.Base or t.Id
end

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
		local part: Part = { Id = hamster.Id, Name = hamster.Name, Kind = "Hamster", Cost = hamster.Cost, Color = hamster.Color, Capacity = hamster.Watts, Spec = "", Level = hamster.Tier - 1 }
		table.insert(Config.Parts, part)
		partsById[part.Id] = part
	end
end

-- So do guns: picking the crate up off the pallet is what makes it yours.
for _, weapon in Config.Weapons do
	if weapon.Cost > 0 then
		local part: Part = { Id = weapon.Id, Name = weapon.Name, Kind = "Weapon", Cost = weapon.Cost, Color = weapon.Color, Spec = weapon.Hint, Level = weapon.Level }
		table.insert(Config.Parts, part)
		partsById[part.Id] = part
	end
end

-- Robots: bought in the Parts Shop like guns, one of each, and they stay for
-- good. Unpack the crate and the robot rolls to its dock beside the pallet and
-- starts on its job. They are slow on purpose: hands are still faster.
export type Robot = {
	Id: string,
	Name: string,
	Job: string, -- "Repair", "Upgrade" or "Build"
	Cost: number,
	Level: number, -- Matrix level needed to buy it
	Color: Color3,
	Hint: string,
	Dock: Vector3, -- plot-local, where it waits
}
Config.Robots = {
	{ Id = "BotFixer", Name = "Fixer Bot", Job = "Repair", Cost = 30000, Level = 2, Color = Color3.fromRGB(255, 170, 50), Hint = "Rolls to damaged turrets and repairs them, raid or no raid.", Dock = Vector3.new(-23, 0, 6) },
	{ Id = "BotSwapper", Name = "Swapper Bot", Job = "Upgrade", Cost = 3000000, Level = 4, Color = Color3.fromRGB(80, 200, 255), Hint = "Takes GPU and PSU crates off the pallet and swaps them in for worse ones.", Dock = Vector3.new(-26.5, 0, 6) },
	{ Id = "BotBuilder", Name = "Builder Bot", Job = "Build", Cost = 400000000, Level = 6, Color = Color3.fromRGB(150, 230, 90), Hint = "Sets down and assembles Rack Kits from the pallet, then fits parts into empty bays.", Dock = Vector3.new(-30, 0, 6) },
} :: { Robot }
Config.RobotRules = {
	Speed = 9, -- studs per second
	ThinkEvery = 1, -- seconds between looking for work
	RepairReach = 6, -- how close the Fixer gets to a turret
	RepairShare = 0.06, -- of a turret's full health per second
	ReviveAt = 0.3, -- an offline turret comes back once it is this healthy
	SwapTime = 6, -- seconds to swap one part
	KitTime = 2, -- seconds to set a kit down
	FitTime = 5, -- seconds to fit a part into an empty bay
	AssembleStepTime = 3, -- seconds per assembly step (by hand it is 1)
	Refund = 0.5, -- the Swapper sells the part it takes out for this share of its price
}

local robotsById: { [string]: Robot } = {}
for _, robot in Config.Robots do
	robotsById[robot.Id] = robot
	local part: Part = { Id = robot.Id, Name = robot.Name, Kind = "Robot", Cost = robot.Cost, Color = robot.Color, Spec = robot.Hint, Level = robot.Level }
	table.insert(Config.Parts, part)
	partsById[part.Id] = part
end

function Config.GetRobot(id: any): Robot?
	if type(id) ~= "string" then
		return nil
	end
	return robotsById[id]
end

-- ── Skills ───────────────────────────────────────────────────────────────
-- Every player has their own skills, on whichever layer they stand. Killing
-- gnomes fills a bar (everyone on the layer gets every kill); each level is one
-- point. A tree is eight skills, bought top to bottom: six passives and two
-- abilities. The level cap pays for two whole trees out of four, so a crew of
-- four can cover everything between them. Skills marked Crew help the whole
-- layer, and two players with the same one get nothing extra for it.
export type SkillTree = { Id: string, Name: string, Color: Color3, Blurb: string }
Config.SkillTrees = {
	{ Id = "Gun", Name = "Gunslinger", Color = Color3.fromRGB(255, 95, 80), Blurb = "Your gun, and what it does to gnomes." },
	{ Id = "Eng", Name = "Engineer", Color = Color3.fromRGB(255, 190, 60), Blurb = "Turrets that hit harder and last longer." },
	{ Id = "Ops", Name = "Operator", Color = Color3.fromRGB(90, 220, 140), Blurb = "The racks, the money, the robots." },
	{ Id = "War", Name = "Warden", Color = Color3.fromRGB(110, 180, 255), Blurb = "Staying alive, and keeping the crew up." },
} :: { SkillTree }

export type Skill = {
	Id: string,
	Tree: string,
	Name: string,
	Row: number, -- 1-5, top to bottom
	Needs: number, -- skills you must already own in this tree
	Value: number, -- the number in its text
	Text: string,
	Crew: boolean?, -- helps the whole layer; the best one among the crew counts
	Ability: boolean?, -- used with a key instead of always on
	Cooldown: number?,
	Duration: number?,
	Radius: number?,
}
Config.Skills = {
	-- Gunslinger
	{ Id = "GunDamage", Tree = "Gun", Name = "Steady Hands", Row = 1, Needs = 0, Value = 0.2, Text = "+20% gun damage." },
	{ Id = "GunRate", Tree = "Gun", Name = "Fast Hands", Row = 1, Needs = 0, Value = 0.15, Text = "Your gun fires 15% faster." },
	{ Id = "Frag", Tree = "Gun", Name = "Frag Grenade", Row = 2, Needs = 2, Value = 12, Ability = true, Cooldown = 20, Radius = 14, Text = "Throw a grenade where you aim: 12 shots' worth of your gun's damage to every gnome in the blast." },
	{ Id = "GunRange", Tree = "Gun", Name = "Long Barrel", Row = 3, Needs = 3, Value = 0.25, Text = "+25% gun range." },
	{ Id = "Crit", Tree = "Gun", Name = "Hollow Points", Row = 3, Needs = 3, Value = 0.15, Text = "15% of your shots hit for triple damage." },
	{ Id = "Execute", Tree = "Gun", Name = "Executioner", Row = 4, Needs = 5, Value = 0.5, Text = "+50% gun damage to gnomes below half health." },
	{ Id = "GunDamage2", Tree = "Gun", Name = "Heavy Rounds", Row = 4, Needs = 5, Value = 0.25, Text = "Another +25% gun damage." },
	{ Id = "Overdrive", Tree = "Gun", Name = "Overdrive", Row = 5, Needs = 7, Value = 2, Ability = true, Cooldown = 60, Duration = 8, Text = "For 8 seconds your gun fires twice as fast and hits 50% harder." },
	-- Engineer
	{ Id = "TurretArmor", Tree = "Eng", Name = "Hardened Plating", Row = 1, Needs = 0, Value = 0.25, Crew = true, Text = "Turrets take 25% less damage." },
	{ Id = "TurretDamage", Tree = "Eng", Name = "Tuned Servos", Row = 1, Needs = 0, Value = 0.15, Crew = true, Text = "Turrets deal 15% more damage." },
	{ Id = "FieldRepair", Tree = "Eng", Name = "Field Repair", Row = 2, Needs = 2, Value = 0.6, Ability = true, Cooldown = 45, Radius = 40, Text = "Every turret within 40 studs of you gets 60% of its health back, dead ones included." },
	{ Id = "TurretDraw", Tree = "Eng", Name = "Efficient Wiring", Row = 3, Needs = 3, Value = 0.25, Crew = true, Text = "Turrets draw 25% less power." },
	{ Id = "ManDamage", Tree = "Eng", Name = "Gunner's Seat", Row = 3, Needs = 3, Value = 0.4, Text = "A turret you fire by hand deals another 40% damage." },
	{ Id = "TurretRange", Tree = "Eng", Name = "Long Sights", Row = 4, Needs = 5, Value = 0.15, Crew = true, Text = "+15% turret range." },
	{ Id = "TurretRate", Tree = "Eng", Name = "Rapid Loaders", Row = 4, Needs = 5, Value = 0.15, Crew = true, Text = "Turrets fire 15% faster." },
	{ Id = "Overclock", Tree = "Eng", Name = "Overclock", Row = 5, Needs = 7, Value = 2, Ability = true, Cooldown = 90, Duration = 10, Text = "For 10 seconds every turret on the layer fires twice as fast." },
	-- Operator
	{ Id = "HoldSpeed", Tree = "Ops", Name = "Quick Hands", Row = 1, Needs = 0, Value = 0.3, Text = "Assembling, pushing, pulling and swapping take 30% less time." },
	{ Id = "Carry", Tree = "Ops", Name = "Pack Mule", Row = 1, Needs = 0, Value = 2, Text = "Carry 2 more parts." },
	{ Id = "Crunch", Tree = "Ops", Name = "Crunch Time", Row = 2, Needs = 2, Value = 2, Ability = true, Cooldown = 120, Duration = 20, Text = "For 20 seconds the layer earns double." },
	{ Id = "Income", Tree = "Ops", Name = "Fine Tuning", Row = 3, Needs = 3, Value = 0.08, Crew = true, Text = "+8% income." },
	{ Id = "Discount", Tree = "Ops", Name = "Haggler", Row = 3, Needs = 3, Value = 0.08, Text = "Everything you order costs 8% less." },
	{ Id = "Bounty", Tree = "Ops", Name = "Salvage", Row = 4, Needs = 5, Value = 0.2, Crew = true, Text = "+20% cash from dead gnomes." },
	{ Id = "RobotSpeed", Tree = "Ops", Name = "Firmware", Row = 4, Needs = 5, Value = 0.5, Crew = true, Text = "Robots move and work 50% faster." },
	{ Id = "Lockdown", Tree = "Ops", Name = "Lockdown", Row = 5, Needs = 7, Value = 1, Ability = true, Cooldown = 90, Duration = 12, Text = "For 12 seconds the racks are sealed: no gnome can pull a GPU." },
	-- Warden
	{ Id = "Health", Tree = "War", Name = "Thick Skin", Row = 1, Needs = 0, Value = 0.4, Text = "+40% health." },
	{ Id = "Speed", Tree = "War", Name = "Light Feet", Row = 1, Needs = 0, Value = 0.15, Text = "Walk 15% faster." },
	{ Id = "Rally", Tree = "War", Name = "Rally", Row = 2, Needs = 2, Value = 0.3, Ability = true, Cooldown = 45, Duration = 8, Radius = 40, Text = "Everyone within 40 studs is healed to full and runs 30% faster for 8 seconds." },
	{ Id = "Regen", Tree = "War", Name = "Second Wind", Row = 3, Needs = 3, Value = 0.03, Text = "Heal 3% of your health every second." },
	{ Id = "ColdAura", Tree = "War", Name = "Cold Presence", Row = 3, Needs = 3, Value = 0.2, Radius = 25, Text = "Gnomes within 25 studs of you walk 20% slower." },
	{ Id = "ExtraDeath", Tree = "War", Name = "Last Stand", Row = 4, Needs = 5, Value = 1, Crew = true, Text = "The crew can go down one more time before a raid is lost." },
	{ Id = "Medic", Tree = "War", Name = "Field Medic", Row = 4, Needs = 5, Value = 0.02, Radius = 30, Text = "Crew within 30 studs of you heal 2% of their health every second." },
	{ Id = "Stasis", Tree = "War", Name = "Stasis Field", Row = 5, Needs = 7, Value = 0.05, Ability = true, Cooldown = 75, Duration = 5, Radius = 35, Text = "Gnomes within 35 studs of you all but stop for 5 seconds. Bosses only slow by half." },
} :: { Skill }
Config.SkillRules = {
	MaxLevel = 16, -- two whole trees
	XpBase = 20, -- kills for the first level
	XpStep = 10, -- more for each level after
	BossXp = 25, -- a boss counts as this many kills
	AbilityKeys = { "R", "T", "Y", "H" }, -- in the order you learned them
	CritDamage = 3,
	OverdriveDamage = 1.5,
}

local skillsById: { [string]: Skill } = {}
for _, skill in Config.Skills do
	skillsById[skill.Id] = skill
end

function Config.GetSkill(id: any): Skill?
	if type(id) ~= "string" then
		return nil
	end
	return skillsById[id]
end

-- xp -> level, xp into the next level, xp that level needs (0 at the cap)
function Config.SkillLevel(xp: number): (number, number, number)
	local rules = Config.SkillRules
	local level = 0
	while level < rules.MaxLevel do
		local need = rules.XpBase + rules.XpStep * level
		if xp < need then
			return level, xp, need
		end
		xp -= need
		level += 1
	end
	return level, 0, 0
end

-- Turrets ship in crates too: order one, carry it out, set it down.
for i, t in Config.TurretTypes do
	local part: Part = { Id = t.Id, Name = t.Name, Kind = "Turret", Cost = t.Cost, Color = t.Color, Spec = t.Hint, Level = t.Level or (i - 1) }
	table.insert(Config.Parts, part)
	partsById[t.Id] = part
end

-- What a Matrix level opens up, as a readable list
function Config.MatrixUnlocks(level: number): string
	local names = {}
	for _, part in Config.Parts do
		if part.Level == level then
			table.insert(names, part.Name)
		end
	end
	for _, list in { Config.CoreTiers, Config.Armor } :: { { any } } do
		for _, item in list do
			if item.Level == level and item.Cost > 0 then
				table.insert(names, item.Name)
			end
		end
	end
	return table.concat(names, ", ")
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
	-- Click a working turret to take its controls: it points where you point and
	-- fires while you hold click, harder and faster than it does by itself
	ManReach = 8, -- how close you must be to take the controls
	ManLeash = 12, -- walk further than this and you let go
	ManRate = 1.4,
	ManRange = 1.15,
	ManDamage = 1.25,
	Margin = 60, -- how far outside the rack grid you can build
}

-- Cable: 0 = just set down, 2 = cabled to the breaker (it won't fire without power)
export type TurretRecord = { Type: string, X: number, Z: number, Level: number, Cable: number }

-- Floor run from the junction box behind a turret to the back of the breaker
function Config.TurretCableRoute(x: number, z: number, footprint: number): { Vector3 }
	local b = Config.Build.Breaker
	local y = 1.15
	local lane = b.X + ((math.abs(x) * 7 + math.abs(z) * 3) % 16) / 10 - 0.8 -- spread the runs out a little
	return {
		Vector3.new(x, y, z + footprint / 2 + 0.4),
		Vector3.new(x, y, b.Z - 3.2),
		Vector3.new(lane, y, b.Z - 3.2),
		Vector3.new(lane, y, b.Z - 1.5),
	}
end

function Config.TurretCableCost(x: number, z: number, footprint: number): number
	local route = Config.TurretCableRoute(x, z, footprint)
	local length = 4
	for i = 2, #route do
		length += (route[i] - route[i - 1]).Magnitude
	end
	return math.ceil(length * Config.Build.PowerPerStud)
end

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
	if
		overlaps(x, z, half, half, Config.MatrixSpot.X, Config.MatrixSpot.Z, 3, 3)
		or overlaps(x, z, half, half, Config.Trash.Spot.X, Config.Trash.Spot.Z, 1.8, 1.8)
		or overlaps(x, z, half, half, -26.5, 6, 5.5, 2) -- robot docks
	then
		return "Spot is taken"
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

-- Flamers and thumpers work at floor level: they can't touch anything that flies
function Config.TurretReachesAir(t: TurretType): boolean
	local base = Config.TurretBase(t)
	return base ~= "Flamer" and base ~= "Thumper"
end

function Config.RaidBudget(compute: number): number
	return math.min(math.floor(2 + 1.2 * compute ^ 0.62), 400)
end

-- Gnomes get tougher (and pay out more) as your datacenter grows
function Config.GnomeMultiplier(compute: number, difficulty: Difficulty?): number
	if compute < 2000 then
		return 1 + compute / 500
	end
	-- Past the early game compute grows a thousandfold per few tiers; gnomes
	-- only keep pace with its order of magnitude so guns and turrets stay useful
	return 5 + (difficulty or Config.Difficulty.Normal).GnomeGrowth * math.log10(compute / 2000)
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
function Config.Grid(racks: { [string]: Rack }, wheels: { [string]: Wheel }, baseSupply: number, otherDraw: number?): (number, number)
	local draw = otherDraw or 0 -- turrets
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
function Config.Economy(racks: { [string]: Rack }, coreTier: number, wheels: { [string]: Wheel }, baseSupply: number, otherDraw: number?): Economy
	local core = Config.CoreTiers[coreTier] or Config.CoreTiers[1]
	local draw, supply = Config.Grid(racks, wheels, baseSupply, otherDraw)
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
