--!strict
-- Server entry: player sessions, the money loop, and validated build actions.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Format)
local DataService = require(script.Parent.DataService)
local PlotService = require(script.Parent.PlotService)
local GnomeService = require(script.Parent.GnomeService)
local CombatService = require(script.Parent.CombatService)
local TurretService = require(script.Parent.TurretService)

local remotes = Instance.new("Folder")
remotes.Name = "Remotes"
local actionRemote = Instance.new("RemoteFunction")
actionRemote.Name = "Action"
actionRemote.Parent = remotes
local fireRemote = Instance.new("RemoteEvent")
fireRemote.Name = "Fire"
fireRemote.Parent = remotes
local fxRemote = Instance.new("RemoteEvent")
fxRemote.Name = "Effects"
fxRemote.Parent = remotes
local notifyRemote = Instance.new("RemoteEvent")
notifyRemote.Name = "Notify"
notifyRemote.Parent = remotes
remotes.Parent = ReplicatedStorage

type Session = {
	Data: DataService.PlayerData,
	Plot: PlotService.Plot,
	CanSave: boolean,
	CashValue: NumberValue,
	Income: number,
	LastAction: number,
	LastShot: number,
	Raid: GnomeService.Raid,
	Defense: TurretService.Defense,
}

local sessions: { [Player]: Session } = {}


local function countRacks(data: DataService.PlayerData): number
	local n = 0
	for _ in data.Racks do
		n += 1
	end
	return n
end

local function refresh(player: Player, session: Session)
	local income = 0
	for _, rack in session.Data.Racks do
		income += Config.RackIncome(rack)
	end
	session.Income = income
	session.CashValue.Value = math.floor(session.Data.Cash)
	player:SetAttribute("Cash", session.Data.Cash)
	player:SetAttribute("Income", income)
	player:SetAttribute("RackCount", countRacks(session.Data))
	player:SetAttribute("RackCost", Config.NextRackCost(countRacks(session.Data)))
	player:SetAttribute("PadCount", Config.PadCount(session.Data.Racks))
	player:SetAttribute("TurretCount", TurretService.Count(session.Defense))
	player:SetAttribute("WeaponTier", session.Data.WeaponTier)
	player:SetAttribute("ArmorTier", session.Data.ArmorTier)
end

-- ── Gear ─────────────────────────────────────────────────────────────────

local function giveWeapon(player: Player, session: Session)
	local character = player.Character
	local backpack = player:FindFirstChildOfClass("Backpack")
	if not backpack then
		return
	end
	local equipped = false
	for _, container in { backpack, character } do
		if container then
			local old = container:FindFirstChild(CombatService.ToolName)
			if old then
				equipped = equipped or old.Parent == character
				old:Destroy()
			end
		end
	end
	local tool = CombatService.BuildTool(Config.Weapons[session.Data.WeaponTier])
	tool.Parent = if equipped and character then character else backpack
end

local function applyArmor(player: Player, session: Session)
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	local maxHealth = Config.Armor[session.Data.ArmorTier].MaxHealth
	local missing = humanoid.MaxHealth - humanoid.Health
	humanoid.MaxHealth = maxHealth
	humanoid.Health = math.max(maxHealth - missing, 1)
end

local function spend(session: Session, cost: number): (boolean, string?)
	if session.Data.Cash < cost then
		return false, `Need {Format.Money(cost)}`
	end
	session.Data.Cash -= cost
	return true
end

-- Each action returns (success, message)
local actions: { [string]: (Session, string, any) -> (boolean, string?) } = {}

function actions.PlaceRack(session, slot)
	if not session.Plot.Pads[slot] then
		return false, "Invalid spot"
	end
	if session.Data.Racks[slot] then
		return false, "Spot already taken"
	end
	local ok, err = spend(session, Config.NextRackCost(countRacks(session.Data)))
	if not ok then
		return false, err
	end
	local rack = { Gpus = {}, Cabled = false }
	session.Data.Racks[slot] = rack
	PlotService.RenderRack(session.Plot, slot, rack)
	PlotService.RefreshPads(session.Plot, session.Data.Racks)
	return true, "Rack placed! Lay a cable to bring it online."
end

function actions.LayCable(session, slot)
	local rack = session.Data.Racks[slot]
	if not rack then
		return false, "No rack there"
	end
	if rack.Cabled then
		return false, "Already online"
	end
	local ok, err = spend(session, Config.CableCost)
	if not ok then
		return false, err
	end
	rack.Cabled = true
	PlotService.RenderRack(session.Plot, slot, rack)
	return true, "Rack online!"
end

function actions.InstallGpu(session, slot, gpuId)
	local rack = session.Data.Racks[slot]
	if not rack then
		return false, "No rack there"
	end
	local gpu = Config.GetGpu(gpuId)
	if not gpu then
		return false, "Unknown GPU"
	end

	local replaceIndex: number? = nil
	if #rack.Gpus >= Config.Rack.GpuSlots then
		-- Rack full: swap out the weakest card if this one is better
		local lowestTier = math.huge
		for i, id in rack.Gpus do
			local existing = Config.GetGpu(id)
			local tier = if existing then existing.Tier else 0
			if tier < lowestTier then
				lowestTier = tier
				replaceIndex = i
			end
		end
		if lowestTier >= gpu.Tier then
			return false, "Rack full. Buy a better GPU to upgrade it."
		end
	end

	local ok, err = spend(session, gpu.Cost)
	if not ok then
		return false, err
	end
	if replaceIndex then
		rack.Gpus[replaceIndex] = gpu.Id
	else
		table.insert(rack.Gpus, gpu.Id)
	end
	PlotService.RenderRack(session.Plot, slot, rack)
	return true, if replaceIndex then `Upgraded to {gpu.Name}!` else `{gpu.Name} installed!`
end

function actions.PlaceTurret(session, typeId, at)
	local tt = Config.GetTurret(typeId)
	if not tt or typeof(at) ~= "Vector3" then
		return false, "Bad request"
	end
	if TurretService.Count(session.Defense) >= Config.Defense.MaxTurrets then
		return false, `Turret limit reached ({Config.Defense.MaxTurrets})`
	end
	-- Snap to the build grid (client sends plot-local coordinates)
	local grid = Config.Defense.Grid
	local x = math.floor(at.X / grid + 0.5) * grid
	local z = math.floor(at.Z / grid + 0.5) * grid
	if x ~= x or z ~= z or math.abs(x) > 1e4 or math.abs(z) > 1e4 then
		return false, "Bad request"
	end
	local blocked = Config.TurretBlocked(x, z, tt.Footprint, Config.PadCount(session.Data.Racks))
		or TurretService.CheckSpace(session.Defense, x, z, tt.Footprint)
	if blocked then
		return false, blocked
	end
	local ok, err = spend(session, tt.Cost)
	if not ok then
		return false, err
	end
	TurretService.Place(session.Defense, tt, x, z)
	return true, `{tt.Name} deployed!`
end

function actions.UpgradeTurret(session, id)
	local t = TurretService.Find(session.Defense, id)
	if not t then
		return false, "No turret there"
	end
	if t.Record.Level >= Config.Defense.MaxLevel then
		return false, "Already max level"
	end
	local cost = Config.UpgradeCost(t.Type, t.Record.Level) :: number
	local ok, err = spend(session, cost)
	if not ok then
		return false, err
	end
	TurretService.Upgrade(session.Defense, t)
	return true, `{t.Type.Name} upgraded to Lv {t.Record.Level}!`
end

function actions.SellTurret(session, id)
	local t = TurretService.Find(session.Defense, id)
	if not t then
		return false, "No turret there"
	end
	local refund = TurretService.Sell(session.Defense, t)
	session.Data.Cash += refund
	return true, `Sold for {Format.Money(refund)}`
end

function actions.BuyWeapon(session)
	local nextTier = session.Data.WeaponTier + 1
	local weapon = Config.Weapons[nextTier]
	if not weapon then
		return false, "Already maxed out!"
	end
	local ok, err = spend(session, weapon.Cost)
	if not ok then
		return false, err
	end
	session.Data.WeaponTier = nextTier
	giveWeapon(session.Plot.Owner, session)
	return true, `Got the {weapon.Name}!`
end

function actions.BuyArmor(session)
	local nextTier = session.Data.ArmorTier + 1
	local armor = Config.Armor[nextTier]
	if not armor then
		return false, "Already maxed out!"
	end
	local ok, err = spend(session, armor.Cost)
	if not ok then
		return false, err
	end
	session.Data.ArmorTier = nextTier
	applyArmor(session.Plot.Owner, session)
	return true, `Suited up in {armor.Name}! ({armor.MaxHealth} HP)`
end

actionRemote.OnServerInvoke = function(player: Player, actionName: any, slot: any, extra: any)
	local session = sessions[player]
	if not session then
		return false, "Still loading..."
	end
	if type(actionName) ~= "string" or type(slot) ~= "string" then
		return false, "Bad request"
	end
	local handler = actions[actionName]
	if not handler then
		return false, "Bad request"
	end
	local now = os.clock()
	if now - session.LastAction < 0.15 then
		return false, "Slow down!"
	end
	session.LastAction = now

	local ok, message = handler(session, slot, extra)
	if ok then
		refresh(player, session)
	end
	return ok, message
end

local function moveToPlot(player: Player, character: Model)
	local session = sessions[player]
	if not session then
		return
	end
	character:WaitForChild("HumanoidRootPart", 5)
	task.wait()
	character:PivotTo(PlotService.SpawnCFrame(session.Plot))
	player:WaitForChild("Backpack", 5)
	giveWeapon(player, session)
	applyArmor(player, session)
end

local function onPlayerAdded(player: Player)
	local data, canSave = DataService.Load(player)
	if not player.Parent then
		return -- left while loading
	end
	if not canSave then
		warn(`[Data] {player.Name}'s progress will not be saved this session.`)
	end

	local plot = PlotService.Create(player)
	for slot, rack in data.Racks do
		PlotService.RenderRack(plot, slot, rack)
	end
	PlotService.RefreshPads(plot, data.Racks)

	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats"
	local cashValue = Instance.new("NumberValue")
	cashValue.Name = "Cash"
	cashValue.Parent = leaderstats
	leaderstats.Parent = player

	local session: Session
	local fx = function(kind, ...)
		fxRemote:FireAllClients(kind, ...)
	end
	local defense = TurretService.New(player, plot.Origin, plot.Model, data.Turrets, fx)
	local raid = GnomeService.Start({
		Owner = player,
		Origin = plot.Origin,
		Parent = plot.Model,
		GetRacks = function()
			return data.Racks
		end,
		RacksChanged = function(slot)
			local rack = data.Racks[slot]
			if rack then
				PlotService.RenderRack(plot, slot, rack)
			end
			refresh(player, session)
		end,
		AddCash = function(amount)
			data.Cash += amount
			refresh(player, session)
		end,
		Notify = function(message, kind)
			notifyRemote:FireClient(player, message, kind)
		end,
		Fx = fx,
		GetTurrets = function()
			return defense.Turrets
		end,
		DamageTurret = function(turret, amount)
			TurretService.Damage(defense, turret, amount)
		end,
		RaidEnded = function()
			TurretService.RepairAll(defense)
		end,
	})
	TurretService.SetRaid(defense, raid)
	session = {
		Data = data,
		Plot = plot,
		CanSave = canSave,
		CashValue = cashValue,
		Income = 0,
		LastAction = 0,
		LastShot = 0,
		Raid = raid,
		Defense = defense,
	}
	sessions[player] = session
	refresh(player, session)

	player.CharacterAdded:Connect(function(character)
		local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
		if humanoid then
			humanoid.Died:Connect(function()
				task.wait(Players.RespawnTime)
				if player.Parent and sessions[player] == session then
					player:LoadCharacter()
				end
			end)
		end
		moveToPlot(player, character)
	end)
	-- Only spawn once the warehouse floor exists (see CharacterAutoLoads below)
	player:LoadCharacter()
end

local function saveSession(player: Player, session: Session)
	if session.CanSave then
		DataService.Save(player, session.Data)
	end
end

-- Characters are spawned by hand after the plot is built; otherwise the first
-- spawn happens while data is still loading and drops into the void.
Players.CharacterAutoLoads = false

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

Players.PlayerRemoving:Connect(function(player)
	local session = sessions[player]
	if not session then
		return
	end
	sessions[player] = nil
	GnomeService.Stop(session.Raid) -- hands stolen GPUs back before saving
	TurretService.Stop(session.Defense)
	PlotService.Destroy(session.Plot)
	saveSession(player, session)
end)

game:BindToClose(function()
	local pending = 0
	for player, session in sessions do
		GnomeService.Stop(session.Raid)
		pending += 1
		task.spawn(function()
			saveSession(player, session)
			pending -= 1
		end)
	end
	local deadline = os.clock() + 25
	while pending > 0 and os.clock() < deadline do
		task.wait(0.1)
	end
end)

-- Gunfire
fireRemote.OnServerEvent:Connect(function(player: Player, aim: any, claimed: any)
	local session = sessions[player]
	if not session then
		return
	end
	local weapon = Config.Weapons[session.Data.WeaponTier]
	local now = os.clock()
	-- A little slack for network jitter
	if now - session.LastShot < 0.8 / weapon.FireRate then
		return
	end
	session.LastShot = now
	local from, to = CombatService.Fire({ Player = player, Weapon = weapon, Raid = session.Raid }, aim, claimed)
	if from and to then
		fxRemote:FireAllClients("Tracer", player, from, to, weapon.Color, weapon.Splash)
	end
end)

-- Money loop
task.spawn(function()
	while true do
		task.wait(Config.TickSeconds)
		for player, session in sessions do
			if session.Income > 0 then
				session.Data.Cash += session.Income * Config.TickSeconds
				refresh(player, session)
			end
		end
	end
end)

-- Autosave
task.spawn(function()
	while true do
		task.wait(Config.AutosaveSeconds)
		for player, session in sessions do
			task.spawn(saveSession, player, session)
		end
	end
end)

-- Studio-only playtest helpers, callable from the command bar:
--   game.ServerStorage.TycoonDebug:Invoke("Cash", 100000)
--   game.ServerStorage.TycoonDebug:Invoke("FillRacks", 6)   -- racks 2..n full of AI Accelerators
--   game.ServerStorage.TycoonDebug:Invoke("Raid")           -- next raid in a few seconds
if game:GetService("RunService"):IsStudio() then
	local debug = Instance.new("BindableFunction")
	debug.Name = "TycoonDebug"
	debug.OnInvoke = function(command: string, value: any)
		local player = Players:GetPlayers()[1]
		local session = player and sessions[player]
		if not session then
			return "no session"
		end
		if command == "Cash" then
			session.Data.Cash += tonumber(value) or 0
		elseif command == "FillRacks" then
			for i = 2, tonumber(value) or 4 do
				local rack = { Gpus = { "Accel", "Accel", "Accel", "Accel" }, Cabled = true }
				session.Data.Racks[tostring(i)] = rack
				PlotService.RenderRack(session.Plot, tostring(i), rack)
			end
			PlotService.RefreshPads(session.Plot, session.Data.Racks)
		elseif command == "Raid" then
			session.Raid.NextAt = os.clock() + 2
		end
		refresh(player, session)
		return "ok"
	end
	debug.Parent = game:GetService("ServerStorage")
end
