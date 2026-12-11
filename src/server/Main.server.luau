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
local BrokerService = require(script.Parent.BrokerService)
local BuildService = require(script.Parent.BuildService)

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
local holdRemote = Instance.new("RemoteEvent")
holdRemote.Name = "Hold"
holdRemote.Parent = remotes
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
	Hands: BuildService.Hands,
	Broker: BrokerService.Broker,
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
	local data = session.Data
	local economy = Config.Economy(data.Racks, data.CoreTier, data.Wheels, data.GridWatts, TurretService.Draw(session.Defense))
	-- Short on power: the GPUs slow down, and so do the turrets
	TurretService.SetPowerFactor(session.Defense, if economy.Draw > economy.Supply then economy.Supply / economy.Draw else 1)
	local income, load, capacity = economy.Income, economy.Load, economy.Capacity
	session.Income = income
	player:SetAttribute("MatrixLevel", data.MatrixLevel)
	player:SetAttribute("MatrixPaid", data.MatrixPaid)
	PlotService.RenderMatrix(session.Plot, data.MatrixLevel, data.MatrixPaid)
	player:SetAttribute("PowerDraw", economy.Draw)
	player:SetAttribute("PowerSupply", economy.Supply)
	PlotService.RenderPower(session.Plot, economy.Draw, economy.Supply)
	player:SetAttribute("CoreTier", session.Data.CoreTier)
	player:SetAttribute("NetLoad", load)
	player:SetAttribute("NetCapacity", capacity)
	PlotService.RenderCore(session.Plot, session.Data.CoreTier, load, capacity)
	session.CashValue.Value = math.floor(session.Data.Cash)
	player:SetAttribute("Cash", session.Data.Cash)
	player:SetAttribute("Income", income)
	player:SetAttribute("RackCount", countRacks(session.Data))
	BuildService.Sync(session.Hands)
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

-- Building is hands-on: see BuildService. (target, extra) mean different
-- things per action; the client sends what it clicked.
function actions.Order(session, partId)
	return BuildService.Order(session.Hands, partId)
end

function actions.PickUp(session, index)
	return BuildService.PickUp(session.Hands, index)
end

function actions.Drop(session)
	return BuildService.Drop(session.Hands)
end

function actions.SetActive(session, index)
	return BuildService.SetActive(session.Hands, index)
end

function actions.SellCrate(session, index)
	return BuildService.SellCrate(session.Hands, index)
end

function actions.BuyPack(session)
	if not BuildService.AtDesk(session.Hands) then
		return false, "Upgrades are bought at the computer"
	end
	return BuildService.BuyPack(session.Hands)
end

function actions.BuyCore(session)
	if not BuildService.AtDesk(session.Hands) then
		return false, "Upgrades are bought at the computer"
	end
	local core = Config.CoreTiers[session.Data.CoreTier + 1]
	if not core then
		return false, "Already maxed out!"
	end
	if core.Level > session.Data.MatrixLevel then
		return false, `Locked. The Matrix wants more from you first (level {core.Level})`
	end
	local ok, err = spend(session, core.Cost)
	if not ok then
		return false, err
	end
	session.Data.CoreTier = core.Tier
	return true, `Network core upgraded: {core.Name} ({Format.Number(core.Capacity)} Gb)`
end

-- Paying the Matrix from the computer: a tenth of the level's price per click
function actions.Invest(session)
	if not BuildService.AtDesk(session.Hands) then
		return false, "Transfers are made at the computer (or feed the obelisk by hand)"
	end
	local nextLevel = Config.MatrixLevels[session.Data.MatrixLevel + 1]
	if not nextLevel then
		return false, "The Matrix wants nothing more. For now."
	end
	local paid, reached = BuildService.Invest(session.Hands, math.ceil(nextLevel.Cost / 10))
	if paid <= 0 then
		return false, "You have nothing to offer"
	end
	if reached then
		return true, BuildService.LevelUpText(reached)
	end
	return true, `Sent {Format.Money(paid)} to the Matrix  ({Format.Money(session.Data.MatrixPaid)} / {Format.Money(nextLevel.Cost)})`
end

function actions.PlaceKit(session, slot)
	return BuildService.PlaceKit(session.Hands, slot)
end

function actions.PlaceWheel(session, key)
	return BuildService.PlaceWheel(session.Hands, key)
end

function actions.PutHamster(session, key)
	return BuildService.PutHamster(session.Hands, key)
end

function actions.TakeHamster(session, key)
	return BuildService.TakeHamster(session.Hands, key)
end

function actions.Insert(session, slot, bay)
	return BuildService.Insert(session.Hands, slot, bay)
end

function actions.Port(session, where, port)
	return BuildService.Port(session.Hands, where, port)
end

function actions.DropCable(session)
	return BuildService.DropCable(session.Hands)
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
	-- Turrets are bought at the computer and arrive as crates: you place the one you carry
	local root = session.Plot.Owner.Character and session.Plot.Owner.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local spot = session.Plot.Origin * Vector3.new(x, 3, z)
	if not root or (root.Position - spot).Magnitude > 70 then
		return false, "Get closer"
	end
	if not BuildService.TakeTurret(session.Hands, tt.Id) then
		return false, `Order a {tt.Name} at the computer and carry it here`
	end
	TurretService.Place(session.Defense, tt, x, z)
	return true, `{tt.Name} set down. Run a power cable to it from the breaker.`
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
	if not BuildService.AtDesk(session.Hands) then
		return false, "Upgrades are bought at the computer"
	end
	local nextTier = session.Data.WeaponTier + 1
	local weapon = Config.Weapons[nextTier]
	if not weapon then
		return false, "Already maxed out!"
	end
	if weapon.Level > session.Data.MatrixLevel then
		return false, `Locked. The Matrix wants more from you first (level {weapon.Level})`
	end
	local ok, err = spend(session, weapon.Cost)
	if not ok then
		return false, err
	end
	session.Data.WeaponTier = nextTier
	giveWeapon(session.Plot.Owner, session)
	return true, `Got the {weapon.Name}!`
end

function actions.BrokerBuy(session, index)
	return BrokerService.Buy(session.Broker, index)
end

function actions.BuyArmor(session)
	if not BuildService.AtDesk(session.Hands) then
		return false, "Upgrades are bought at the computer"
	end
	local nextTier = session.Data.ArmorTier + 1
	local armor = Config.Armor[nextTier]
	if not armor then
		return false, "Already maxed out!"
	end
	if armor.Level > session.Data.MatrixLevel then
		return false, `Locked. The Matrix wants more from you first (level {armor.Level})`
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
	if now - session.LastAction < 0.1 then
		return false, nil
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
	BuildService.OnCharacter(session.Hands, character)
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
	local hands = BuildService.New(player, plot, data, {
		Changed = function()
			if session then
				refresh(player, session)
			end
		end,
		Notify = function(message, kind)
			notifyRemote:FireClient(player, message, kind)
		end,
		HoldDone = function(key, again, message, ok)
			holdRemote:FireClient(player, key, again, message, ok)
		end,
	})
	hands.Defense = defense
	local raid = GnomeService.Start({
		Owner = player,
		Origin = plot.Origin,
		Parent = plot.Model,
		GetRacks = function()
			return data.Racks
		end,
		RacksChanged = function(slot)
			BuildService.Render(hands, slot)
			refresh(player, session)
		end,
		StorePart = function(partId)
			return BuildService.Store(hands, partId)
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
	local broker = BrokerService.Start({
		Owner = player,
		Origin = plot.Origin,
		Parent = plot.Model,
		IsCalm = function()
			return raid.State == "Calm" and raid.Count <= 0
		end,
		GetLevel = function()
			return data.MatrixLevel
		end,
		GetCash = function()
			return data.Cash
		end,
		TakeCash = function(amount)
			data.Cash -= amount
			if session then
				refresh(player, session)
			end
		end,
		Deliver = function(partId)
			return BuildService.Store(hands, partId)
		end,
		Notify = function(message, kind)
			notifyRemote:FireClient(player, message, kind)
		end,
	})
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
		Hands = hands,
		Broker = broker,
	}
	sessions[player] = session
	refresh(player, session)

	player.CharacterAdded:Connect(function(character)
		local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
		if humanoid then
			humanoid.Died:Connect(function()
				BuildService.StopHold(hands)
				BuildService.DropCable(hands)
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
	BrokerService.Stop(session.Broker)
	GnomeService.Stop(session.Raid) -- hands stolen GPUs back before saving
	BuildService.Stop(session.Hands) -- carried parts go back on the pallet
	TurretService.Stop(session.Defense)
	PlotService.Destroy(session.Plot)
	saveSession(player, session)
end)

game:BindToClose(function()
	local pending = 0
	for player, session in sessions do
		GnomeService.Stop(session.Raid)
		BuildService.Stop(session.Hands)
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

-- Hold-to-work: assembling racks, pushing parts in, pulling them out
holdRemote.OnServerEvent:Connect(function(player: Player, command: any, action: any, slot: any, bay: any)
	local session = sessions[player]
	if not session then
		return
	end
	if command == "Start" then
		BuildService.StartHold(session.Hands, action, slot, bay)
	else
		BuildService.StopHold(session.Hands)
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
--   game.ServerStorage.TycoonDebug:Invoke("FillRacks", 6)   -- racks 2..n built, wired and full of AI Accelerators
--   game.ServerStorage.TycoonDebug:Invoke("Kit", 2)         -- a bare, unwired rack in slot n
--   game.ServerStorage.TycoonDebug:Invoke("Matrix", 5)      -- set the Matrix level
--   game.ServerStorage.TycoonDebug:Invoke("Wheels", 2)      -- n running hamster wheels
--   game.ServerStorage.TycoonDebug:Invoke("Raid")           -- next raid in a few seconds
--   game.ServerStorage.TycoonDebug:Invoke("Turrets")        -- one of every turret, uncabled
--   game.ServerStorage.TycoonDebug:Invoke("Broker")         -- Mr. Nil turns up now
--   game.ServerStorage.TycoonDebug:Invoke("Wave", "BloodMoon") -- next raid is that special wave (needs GPUs running)
--   game.ServerStorage.TycoonDebug:Invoke("Spawn", "Imp")   -- a gnome of that kind (all kinds if nil)
--   game.ServerStorage.TycoonDebug:Invoke("Spawn", "Grimbold") -- a boss: Grimbold, Krumpus, Skullwrench, Malgrim, Zargothrax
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
				local rack = Config.StarterRack()
				rack.Bays.Psu.Id = "Psu3"
				for n = 1, Config.Rack.GpuSlots do
					rack.Bays["G" .. n] = { Id = "Accel", Seated = true }
					rack.Patch["G" .. n] = n
				end
				session.Data.Racks[tostring(i)] = rack
				BuildService.Render(session.Hands, tostring(i))
			end
			PlotService.RefreshPads(session.Plot, session.Data.Racks)
		elseif command == "Kit" then
			local slot = tostring(tonumber(value) or 2)
			local rack = Config.NewRack()
			rack.Built = true
			session.Data.Racks[slot] = rack
			BuildService.Render(session.Hands, slot)
			PlotService.RefreshPads(session.Plot, session.Data.Racks)
		elseif command == "FillWith" then
			-- racks 2..4 full of the given GPU, with the biggest PSU
			for i = 2, 4 do
				local rack = Config.StarterRack()
				rack.Bays.Psu.Id = "Psu10"
				for n = 1, Config.Rack.GpuSlots do
					rack.Bays["G" .. n] = { Id = tostring(value), Seated = true }
					rack.Patch["G" .. n] = n
				end
				session.Data.Racks[tostring(i)] = rack
				BuildService.Render(session.Hands, tostring(i))
			end
			PlotService.RefreshPads(session.Plot, session.Data.Racks)
		elseif command == "Wave" then
			-- a special wave by id (BloodMoon, Blackout, GoldRush, Swarm, Titans, Undermined, Glitch), in a few seconds
			GnomeService.ForceWave(session.Raid, tostring(value))
			session.Raid.NextAt = os.clock() + 3
		elseif command == "Broker" then
			return BrokerService.Arrive(session.Broker)
		elseif command == "Turrets" then
			-- one of every turret in a row behind the racks, not yet cabled
			for i, tt in Config.TurretTypes do
				TurretService.Place(session.Defense, tt, -64 + i * 8, 36)
			end
		elseif command == "Spawn" then
			-- one of every gnome kind in a line (or just the named one), for looking at
			local n = 0
			for _, kind in Config.GnomeKinds do
				if (value == nil and not kind.Boss) or value == kind.Id then
					GnomeService.SpawnKind(session.Raid, kind.Id, Vector3.new(-48 + n * 8, 0, 40), 0)
					n += 1
				end
			end
		elseif command == "Matrix" then
			session.Data.MatrixLevel = math.clamp(tonumber(value) or 0, 0, #Config.MatrixLevels)
			session.Data.MatrixPaid = 0
		elseif command == "Wheels" then
			for i = 1, tonumber(value) or 1 do
				session.Data.Wheels["W" .. i] = { Built = true, Progress = 0, Hamster = "Ham5", Cable = 2 }
				BuildService.RenderWheel(session.Hands, "W" .. i)
			end
			PlotService.RefreshWheelPads(session.Plot, session.Data.Wheels)
		elseif command == "Raid" then
			session.Raid.NextAt = os.clock() + 2
		end
		refresh(player, session)
		return "ok"
	end
	debug.Parent = game:GetService("ServerStorage")
end
