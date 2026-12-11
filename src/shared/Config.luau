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

Config.CableCost = 10

export type Gpu = {
	Id: string,
	Name: string,
	Tier: number,
	Cost: number,
	Income: number,
	Color: Color3,
}

Config.Gpus = {
	{ Id = "Basic", Name = "Basic GPU", Tier = 1, Cost = 20, Income = 1, Color = Color3.fromRGB(80, 210, 120) },
	{ Id = "Pro", Name = "Pro GPU", Tier = 2, Cost = 180, Income = 7, Color = Color3.fromRGB(70, 150, 255) },
	{ Id = "Accel", Name = "AI Accelerator", Tier = 3, Cost = 1500, Income = 45, Color = Color3.fromRGB(200, 90, 255) },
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

export type Rack = { Gpus: { string }, Cabled: boolean }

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
	FirstDelay = 45, -- seconds after you first own a GPU
	Interval = 40, -- calm time between the end of a raid and the next one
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
	return nil
end

-- Total GPU income: what the gnomes smell.
function Config.ComputePower(racks: { [string]: Rack }): number
	local total = 0
	for _, rack in racks do
		for _, id in rack.Gpus do
			local gpu = gpusById[id]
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
	if not rack.Cabled then
		return 0
	end
	local income = Config.Rack.BaseIncome
	for _, id in rack.Gpus do
		local gpu = gpusById[id]
		if gpu then
			income += gpu.Income
		end
	end
	return income
end

return Config
