--!strict
-- Loads and saves player progress. If DataStores are unavailable (e.g. Studio
-- without API access) the player still plays, but nothing is saved.

local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

export type PlayerData = {
	Version: number,
	Cash: number,
	Racks: { [string]: Config.Rack }, -- keyed by pad slot ("1".."MaxRacks")
	Weapons: { string }, -- guns owned (Config.Weapons ids); the pistol is always one of them
	Weapon: string, -- the one in hand
	Robots: { string }, -- robots owned (Config.Robots ids)
	Skills: { string }, -- this player's own skills (Config.Skills ids), in the order learned
	SkillXp: number,
	ArmorTier: number,
	Turrets: { Config.TurretRecord },
	Stock: { string }, -- part ids waiting on the delivery pallet (carried parts are saved here too)
	PackTier: number,
	PalletTier: number, -- how many crates the pallet holds (Config.Pallets)
	PermitTier: number, -- how many turrets you may place (Config.TurretPermits)
	CoreTier: number, -- network core level (Config.CoreTiers)
	CoreSteps: number?, -- 2 once CoreTier counts the in-between tiers
	Wheels: { [string]: Config.Wheel }, -- hamster wheels, keyed "W1".."W12"
	GridWatts: number, -- what the breaker supplies before any wheels
	MatrixLevel: number, -- how far the Matrix has let you in (Config.MatrixLevels)
	MatrixPaid: number, -- money put toward the next level
	Easy: boolean?, -- this layer plays on Easy (Config.Difficulty)
	Prestige: number?, -- times this player has rebooted reality (Config.Prestige)
}

local DataService = {}

local store: DataStore? = nil
do
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(Config.DataStoreName)
	end)
	if ok then
		store = result
	else
		warn("[Data] DataStore unavailable, progress will not save:", result)
	end
end

local function defaultData(): PlayerData
	return {
		Version = 2,
		Cash = Config.StartingCash,
		Racks = { ["1"] = Config.StarterRack() },
		Weapons = { Config.Weapons[1].Id },
		Weapon = Config.Weapons[1].Id,
		Robots = {},
		Skills = {},
		SkillXp = 0,
		ArmorTier = 1,
		Turrets = {},
		Stock = {},
		PackTier = 1,
		PalletTier = 1,
		PermitTier = 1,
		CoreTier = 1,
		CoreSteps = 2,
		Wheels = {},
		GridWatts = Config.Power.BaseSupply,
		MatrixLevel = 0,
		MatrixPaid = 0,
		Easy = false,
		Prestige = 0,
	}
end

-- Version 1 racks were just a GPU list and a "cabled" flag. Hand them back
-- fully built so nobody loses a working datacenter.
local function upgradeRack(old: any): Config.Rack
	local rack = Config.StarterRack()
	rack.Net = if old.Cabled == true then 2 else 0
	local watts, n = 0, 0
	if type(old.Gpus) == "table" then
		for _, id in old.Gpus do
			local gpu = Config.GetGpu(id)
			if gpu and n < Config.Rack.GpuSlots then
				n += 1
				rack.Bays["G" .. n] = { Id = gpu.Id, Seated = true }
				rack.Patch["G" .. n] = n
				watts += gpu.Watts
			end
		end
	end
	rack.Bays.Psu = { Id = if watts > 800 then "Psu3" elseif watts > 300 then "Psu2" else "Psu1", Seated = true }
	return rack
end

local function cleanRack(raw: any): Config.Rack
	local rack = Config.NewRack()
	rack.Built = raw.Built == true
	rack.Progress = math.clamp(math.floor(tonumber(raw.Progress) or 0), 0, Config.Build.AssembleSteps - 1)
	rack.Power = math.clamp(math.floor(tonumber(raw.Power) or 0), 0, 2)
	rack.Net = math.clamp(math.floor(tonumber(raw.Net) or 0), 0, 2)
	if not rack.Built then
		rack.Power, rack.Net = 0, 0
		return rack
	end
	if type(raw.Bays) == "table" then
		for _, bay in Config.Bays do
			local state = raw.Bays[bay.Id]
			local part = if type(state) == "table" then Config.GetPart(state.Id) else nil
			if part and part.Kind == bay.Kind then
				rack.Bays[bay.Id] = { Id = part.Id, Seated = state.Seated == true }
			end
		end
	end
	if type(raw.Patch) == "table" then
		local used = {}
		for _, bay in Config.Bays do
			local port = tonumber(raw.Patch[bay.Id])
			if bay.Kind == "Gpu" and port and port % 1 == 0 and port >= 1 and port <= Config.Rack.GpuSlots and not used[port] then
				used[port] = true
				rack.Patch[bay.Id] = port
			end
		end
	end
	return rack
end

local function reconcile(raw: any): PlayerData
	if type(raw) ~= "table" then
		return defaultData()
	end
	local data: PlayerData = {
		Version = 2,
		Cash = tonumber(raw.Cash) or Config.StartingCash,
		Racks = {},
		Weapons = { Config.Weapons[1].Id },
		Weapon = Config.Weapons[1].Id,
		Robots = {},
		Skills = {},
		SkillXp = math.max(math.floor(tonumber(raw.SkillXp) or 0), 0),
		ArmorTier = math.clamp(math.floor(tonumber(raw.ArmorTier) or 1), 1, #Config.Armor),
		Turrets = {},
		Stock = {},
		PackTier = math.clamp(math.floor(tonumber(raw.PackTier) or 1), 1, #Config.Packs),
		PalletTier = math.clamp(math.floor(tonumber(raw.PalletTier) or 1), 1, #Config.Pallets),
		PermitTier = math.clamp(math.floor(tonumber(raw.PermitTier) or 1), 1, #Config.TurretPermits),
		CoreTier = 1,
		CoreSteps = 2,
		Wheels = {},
		GridWatts = Config.Power.BaseSupply,
		MatrixLevel = 0,
		MatrixPaid = 0,
	}
	local owned: { [string]: boolean } = { [Config.Weapons[1].Id] = true }
	if type(raw.Weapons) == "table" then
		for _, id in raw.Weapons do
			if Config.GetWeapon(id) and not owned[id] then
				owned[id] = true
				table.insert(data.Weapons, id)
			end
		end
	end
	-- Saves from when guns were one line of upgrades: you own every gun up to your tier
	local oldTier = math.clamp(math.floor(tonumber(raw.WeaponTier) or 0), 0, 10)
	for tier = 2, oldTier do
		local id = Config.Weapons[tier].Id
		if not owned[id] then
			owned[id] = true
			table.insert(data.Weapons, id)
		end
	end
	if type(raw.Weapon) == "string" and owned[raw.Weapon] then
		data.Weapon = raw.Weapon
	elseif oldTier >= 1 then
		data.Weapon = Config.Weapons[oldTier].Id
	end
	if type(raw.Skills) == "table" then
		local level = Config.SkillLevel(data.SkillXp)
		for _, id in raw.Skills do
			if Config.GetSkill(id) and not table.find(data.Skills, id) and #data.Skills < level then
				table.insert(data.Skills, id)
			end
		end
	end
	if type(raw.Robots) == "table" then
		for _, id in raw.Robots do
			if Config.GetRobot(id) and not table.find(data.Robots, id) then
				table.insert(data.Robots, id)
			end
		end
	end
	if type(raw.Stock) == "table" then
		for _, id in raw.Stock do
			if Config.GetPart(id) and #data.Stock < Config.Pallets[data.PalletTier].Slots + 8 then
				table.insert(data.Stock, id)
			end
		end
	end
	local legacy = (tonumber(raw.Version) or 1) < 2
	local legacyTurretWatts = 0
	if type(raw.Turrets) == "table" then
		for _, t in raw.Turrets do
			if type(t) == "table" and Config.GetTurret(t.Type) and #data.Turrets < Config.TurretPermits[data.PermitTier].Max then
				local x, z = tonumber(t.X), tonumber(t.Z)
				if x and z and x == x and z == z then
					table.insert(data.Turrets, {
						Type = t.Type,
						X = x,
						Z = z,
						Level = math.clamp(math.floor(tonumber(t.Level) or 1), 1, Config.Defense.MaxLevel),
						-- Turrets saved before they needed power stay wired up
						Cable = if t.Cable == 0 then 0 else 2,
					})
					if t.Cable == nil then
						legacyTurretWatts += (Config.GetTurret(t.Type) :: Config.TurretType).Watts
					end
				end
			end
		end
	end
	if type(raw.Racks) == "table" then
		for key, rack in raw.Racks do
			local index = tonumber(key)
			if index and index % 1 == 0 and index >= 1 and index <= Config.MaxRacks and type(rack) == "table" then
				data.Racks[tostring(index)] = if legacy then upgradeRack(rack) else cleanRack(rack)
			end
		end
	end
	if next(data.Racks) == nil then
		data.Racks["1"] = Config.StarterRack()
	end
	local savedCore = tonumber(raw.CoreTier)
	if savedCore then
		savedCore = math.floor(savedCore)
		if raw.CoreSteps ~= 2 then
			savedCore = savedCore * 2 - 1 -- saved before the in-between tiers: same core, new number
		end
		data.CoreTier = math.clamp(savedCore, 1, #Config.CoreTiers)
	else
		-- Saved before cores had tiers: start with one that carries what they already run
		local _, load = Config.Network(data.Racks, #Config.CoreTiers)
		data.CoreTier = Config.CoreFor(load)
	end
	if type(raw.Wheels) == "table" then
		for key, wheel in raw.Wheels do
			if Config.WheelIndex(key) and type(wheel) == "table" then
				local clean = Config.NewWheel()
				clean.Built = wheel.Built == true
				clean.Progress = math.clamp(math.floor(tonumber(wheel.Progress) or 0), 0, Config.Power.AssembleSteps - 1)
				if clean.Built then
					clean.Hamster = if Config.GetHamster(wheel.Hamster) then wheel.Hamster else nil
					clean.Cable = if wheel.Cable == 2 then 2 else 0
				end
				data.Wheels[key] = clean
			end
		end
		data.GridWatts = math.max(tonumber(raw.GridWatts) or 0, Config.Power.BaseSupply) + legacyTurretWatts
	else
		-- Saved before power was limited: the breaker keeps supplying what they already draw
		local draw = Config.Grid(data.Racks, {}, 0, legacyTurretWatts)
		data.GridWatts = math.max(draw, Config.Power.BaseSupply)
	end
	local savedLevel = tonumber(raw.MatrixLevel)
	if savedLevel then
		data.MatrixLevel = math.clamp(math.floor(savedLevel), 0, #Config.MatrixLevels)
		data.MatrixPaid = math.max(tonumber(raw.MatrixPaid) or 0, 0)
	else
		-- Saved before the Matrix asked for anything: keep access to whatever they already own
		local level = Config.CoreTiers[data.CoreTier].Level
		local function own(id: string?)
			local part = Config.GetPart(id)
			level = math.max(level, if part then part.Level or 0 else 0)
		end
		for _, rack in data.Racks do
			for _, state in rack.Bays do
				own(state.Id)
			end
		end
		for _, id in data.Stock do
			own(id)
		end
		for _, wheel in data.Wheels do
			own(wheel.Hamster)
		end
		for _, turret in data.Turrets do
			own(turret.Type)
		end
		data.MatrixLevel = math.min(level, #Config.MatrixLevels)
	end
	data.Easy = raw.Easy == true
	data.Prestige = math.clamp(math.floor(tonumber(raw.Prestige) or 0), 0, #Config.Prestige)
	return data
end

local function keyFor(player: Player): string
	return "player_" .. player.UserId
end

-- A brand-new save (used when a player resets their progress).
function DataService.Default(): PlayerData
	return defaultData()
end

-- Returns the data and whether it is safe to save it back.
function DataService.Load(player: Player): (PlayerData, boolean)
	local ds = store
	if not ds then
		return defaultData(), false
	end
	for attempt = 1, 3 do
		local ok, result = pcall(function()
			return ds:GetAsync(keyFor(player))
		end)
		if ok then
			return reconcile(result), true
		end
		warn(`[Data] Load failed for {player.Name} (attempt {attempt}):`, result)
		if string.find(tostring(result), "Studio access to APIs is not allowed", 1, true) then
			break -- retrying won't help; enable API access in Game Settings > Security to save in Studio
		end
		task.wait(attempt)
	end
	-- Don't save over real data we failed to read.
	return defaultData(), false
end

function DataService.Save(player: Player, data: PlayerData): boolean
	local ds = store
	if not ds then
		return false
	end
	local ok, err = pcall(function()
		ds:SetAsync(keyFor(player), data, { player.UserId })
	end)
	if not ok then
		warn(`[Data] Save failed for {player.Name}:`, err)
	end
	return ok
end

return DataService
