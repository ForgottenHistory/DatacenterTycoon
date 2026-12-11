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
	WeaponTier: number,
	ArmorTier: number,
	Turrets: { Config.TurretRecord },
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
		Version = 1,
		Cash = Config.StartingCash,
		Racks = { ["1"] = { Gpus = {}, Cabled = true } },
		WeaponTier = 1,
		ArmorTier = 1,
		Turrets = {},
	}
end

local function reconcile(raw: any): PlayerData
	if type(raw) ~= "table" then
		return defaultData()
	end
	local data: PlayerData = {
		Version = 1,
		Cash = tonumber(raw.Cash) or Config.StartingCash,
		Racks = {},
		WeaponTier = math.clamp(math.floor(tonumber(raw.WeaponTier) or 1), 1, #Config.Weapons),
		ArmorTier = math.clamp(math.floor(tonumber(raw.ArmorTier) or 1), 1, #Config.Armor),
		Turrets = {},
	}
	if type(raw.Turrets) == "table" then
		for _, t in raw.Turrets do
			if type(t) == "table" and Config.GetTurret(t.Type) and #data.Turrets < Config.Defense.MaxTurrets then
				local x, z = tonumber(t.X), tonumber(t.Z)
				if x and z and x == x and z == z then
					table.insert(data.Turrets, {
						Type = t.Type,
						X = x,
						Z = z,
						Level = math.clamp(math.floor(tonumber(t.Level) or 1), 1, Config.Defense.MaxLevel),
					})
				end
			end
		end
	end
	if type(raw.Racks) == "table" then
		for key, rack in raw.Racks do
			local index = tonumber(key)
			if index and index % 1 == 0 and index >= 1 and index <= Config.MaxRacks and type(rack) == "table" then
				local gpus = {}
				if type(rack.Gpus) == "table" then
					for _, id in rack.Gpus do
						if Config.GetGpu(id) and #gpus < Config.Rack.GpuSlots then
							table.insert(gpus, id)
						end
					end
				end
				data.Racks[tostring(index)] = { Gpus = gpus, Cabled = rack.Cabled == true }
			end
		end
	end
	if next(data.Racks) == nil then
		data.Racks["1"] = { Gpus = {}, Cabled = true }
	end
	return data
end

local function keyFor(player: Player): string
	return "player_" .. player.UserId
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
