--!strict
-- Server entry: layers (one datacenter each), the players on them, the money
-- loop, and validated build actions.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Format)
local DataService = require(script.Parent.DataService)
local PlotService = require(script.Parent.PlotService)
local GnomeService = require(script.Parent.GnomeService)
local CombatService = require(script.Parent.CombatService)
local TurretService = require(script.Parent.TurretService)
local BrokerService = require(script.Parent.BrokerService)
local RobotService = require(script.Parent.RobotService)
local BuildService = require(script.Parent.BuildService)
local PrestigeService = require(script.Parent.PrestigeService)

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
local abilityRemote = Instance.new("RemoteEvent") -- a skill ability: its id, and where the player is aiming
abilityRemote.Name = "Ability"
abilityRemote.Parent = remotes
local aimRemote = Instance.new("RemoteEvent") -- a player at a turret's controls: where they point, and the trigger
aimRemote.Name = "TurretAim"
aimRemote.Parent = remotes
remotes.Parent = ReplicatedStorage

-- A layer is one datacenter: its save, its plot and everything running on it.
-- Its host owns the save; anyone else standing on it is a co-op partner and
-- shares its cash, upgrades and raids for as long as they stay.
type Floor = {
	Host: Player,
	Data: DataService.PlayerData,
	Plot: PlotService.Plot,
	CanSave: boolean,
	Income: number,
	Raid: GnomeService.Raid,
	Defense: TurretService.Defense,
	Robots: RobotService.Crew,
	IncomeScale: number, -- crew skill
	CrunchUntil: number, -- os.clock(): Crunch Time doubles income until then
	Broker: BrokerService.Broker,
	Members: { Player },
	Attrs: { [string]: any }, -- HUD values everyone on the layer sees
	Record: Configuration, -- what the elevator panel lists
	LastSave: number,
	Open: boolean,
}

-- One per player: where they are, and what is in their hands
type Seat = {
	Player: Player,
	Home: Floor?,
	Floor: Floor?,
	Hands: BuildService.Hands?,
	CashValue: NumberValue,
	LastAction: number,
	LastShot: number,
	Riding: boolean,
	Weapon: string?, -- the gun this player has out, of the ones the layer owns
	Cooldowns: { [string]: number }, -- ability id -> os.clock() it is ready again
	OverdriveUntil: number,
	RallyUntil: number,
}

-- What an action handler gets: the player, and the layer they are standing on
type Session = {
	Player: Player,
	Seat: Seat,
	Floor: Floor,
	Data: DataService.PlayerData,
	Plot: PlotService.Plot,
	Defense: TurretService.Defense,
	Hands: BuildService.Hands,
	Broker: BrokerService.Broker,
	Raid: GnomeService.Raid,
}

local seats: { [Player]: Seat } = {}
local floors: { [Floor]: boolean } = {}

local floorRecords = Instance.new("Folder")
floorRecords.Name = "Floors"
floorRecords.Parent = ReplicatedStorage

local function sessionOf(player: Player): Session?
	local seat = seats[player]
	local floor = seat and seat.Floor
	local hands = seat and seat.Hands
	if not seat or not floor or not hands then
		return nil
	end
	return {
		Player = player,
		Seat = seat,
		Floor = floor,
		Data = floor.Data,
		Plot = floor.Plot,
		Defense = floor.Defense,
		Hands = hands,
		Broker = floor.Broker,
		Raid = floor.Raid,
	}
end

local function countRacks(data: DataService.PlayerData): number
	local n = 0
	for _ in data.Racks do
		n += 1
	end
	return n
end

local function setAttr(floor: Floor, name: string, value: any)
	floor.Attrs[name] = value
	for _, member in floor.Members do
		member:SetAttribute(name, value)
	end
end

local function notify(floor: Floor, message: string, kind: string, only: Player?)
	for _, member in floor.Members do
		if not only or member == only then
			notifyRemote:FireClient(member, message, kind)
		end
	end
end

local function updateRecord(floor: Floor)
	local record = floor.Record
	record:SetAttribute("Level", floor.Data.MatrixLevel)
	record:SetAttribute("Crew", #floor.Members)
	record:SetAttribute("Raid", floor.Raid.State)
end

local function refresh(floor: Floor)
	if not floor.Open then
		return
	end
	local data = floor.Data
	local economy = Config.Economy(data.Racks, data.CoreTier, data.Wheels, data.GridWatts, TurretService.Draw(floor.Defense))
	-- Short on power: the GPUs slow down, and so do the turrets
	TurretService.SetPowerFactor(floor.Defense, if economy.Draw > economy.Supply then economy.Supply / economy.Draw else 1)
	local income, load, capacity = economy.Income, economy.Load, economy.Capacity
	income *= Config.GetDifficulty(data.Easy).Income
	income *= Config.PrestigeIncome(data.Prestige)
	income *= floor.IncomeScale * (if os.clock() < floor.CrunchUntil then (Config.GetSkill("Crunch") :: Config.Skill).Value else 1)
	floor.Income = income
	setAttr(floor, "Easy", data.Easy == true)
	setAttr(floor, "MatrixLevel", data.MatrixLevel)
	setAttr(floor, "MatrixPaid", data.MatrixPaid)
	PlotService.RenderMatrix(floor.Plot, data.MatrixLevel, data.MatrixPaid)
	setAttr(floor, "PowerDraw", economy.Draw)
	setAttr(floor, "PowerSupply", economy.Supply)
	PlotService.RenderPower(floor.Plot, economy.Draw, economy.Supply)
	setAttr(floor, "CoreTier", data.CoreTier)
	setAttr(floor, "NetLoad", load)
	setAttr(floor, "NetCapacity", capacity)
	PlotService.RenderCore(floor.Plot, data.CoreTier, load, capacity)
	setAttr(floor, "Cash", data.Cash)
	setAttr(floor, "Income", income)
	setAttr(floor, "RackCount", countRacks(data))
	setAttr(floor, "PadCount", Config.PadCount(data.Racks))
	setAttr(floor, "TurretCount", TurretService.Count(floor.Defense))
	setAttr(floor, "TurretMax", Config.TurretPermits[data.PermitTier].Max)
	setAttr(floor, "PermitTier", data.PermitTier)
	setAttr(floor, "Weapons", table.concat(data.Weapons, ","))
	setAttr(floor, "Robots", table.concat(data.Robots, ","))
	setAttr(floor, "ArmorTier", data.ArmorTier)
	setAttr(floor, "Crew", #floor.Members)
	for _, member in floor.Members do
		local seat = seats[member]
		if seat then
			seat.CashValue.Value = math.floor(data.Cash)
			if seat.Hands then
				BuildService.Sync(seat.Hands)
			end
		end
	end
	updateRecord(floor)
end

-- ── Gear ─────────────────────────────────────────────────────────────────

-- The gun a player has out: their own pick among the layer's guns, or else the host's
local function weaponOf(player: Player, data: DataService.PlayerData): Config.Weapon
	local seat = seats[player]
	local id = seat and seat.Weapon
	if not id or not table.find(data.Weapons, id) then
		id = data.Weapon
		if seat then
			seat.Weapon = id
		end
	end
	local weapon = Config.GetWeapon(id) or Config.Weapons[1]
	player:SetAttribute("Weapon", weapon.Id)
	return weapon
end

-- Everyone on a layer shares its guns and wears its armour
local function giveWeapon(player: Player, data: DataService.PlayerData)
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
	local tool = CombatService.BuildTool(weaponOf(player, data))
	PrestigeService.Gild(tool, (player:GetAttribute("Prestige") :: number?) or 0)
	tool.Parent = if equipped and character then character else backpack
end

-- A player's skills are their own, saved with their own layer wherever they stand
local function skillValue(player: Player, id: string): number
	local seat = seats[player]
	local home = seat and seat.Home
	if home and table.find(home.Data.Skills, id) then
		return (Config.GetSkill(id) :: Config.Skill).Value
	end
	return 0
end

local function applyArmor(player: Player, data: DataService.PlayerData)
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	local seat = seats[player]
	local speed = 16 * (1 + skillValue(player, "Speed")) * (if seat and os.clock() < seat.RallyUntil then 1 + (Config.GetSkill("Rally") :: Config.Skill).Value else 1)
	local floor = seat and seat.Floor
	if floor and floor.Raid.Slowed[humanoid] then
		floor.Raid.Slowed[humanoid] = speed -- a gnome is hanging on: this is what they get back
	else
		humanoid.WalkSpeed = speed
	end
	local maxHealth = math.floor(Config.Armor[data.ArmorTier].MaxHealth * (1 + skillValue(player, "Health")))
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

-- ── Layers ───────────────────────────────────────────────────────────────

local function fx(kind: string, ...: any)
	fxRemote:FireAllClients(kind, ...)
end

-- A crate onto the layer's pallet, whoever (if anyone) is there to see it
local function storePart(floor: Floor, partId: string): boolean
	for _, member in floor.Members do
		local seat = seats[member]
		if seat and seat.Hands then
			return BuildService.Store(seat.Hands, partId)
		end
	end
	local data = floor.Data
	if #data.Stock >= Config.Build.StockMax + 8 or not Config.GetPart(partId) then
		return false
	end
	table.insert(data.Stock, partId)
	PlotService.RenderStock(floor.Plot, data.Stock)
	return true
end

-- ── Skills ───────────────────────────────────────────────────────────────

local function syncSkills(player: Player)
	local seat = seats[player]
	local home = seat and seat.Home
	if not home then
		return
	end
	local data = home.Data
	local level, into, need = Config.SkillLevel(data.SkillXp)
	player:SetAttribute("Skills", table.concat(data.Skills, ","))
	player:SetAttribute("SkillLevel", level)
	player:SetAttribute("SkillXp", into)
	player:SetAttribute("SkillNeed", need)
	player:SetAttribute("SkillPoints", level - #data.Skills)
	player:SetAttribute("GunRate", 1 + skillValue(player, "GunRate"))
	player:SetAttribute("GunRange", 1 + skillValue(player, "GunRange"))
	player:SetAttribute("HoldScale", 1 - skillValue(player, "HoldSpeed"))
	player:SetAttribute("ManBonus", skillValue(player, "ManDamage"))
end

-- Crew skills: the best one among the players on the layer counts
local function crewValue(floor: Floor, id: string): number
	local best = 0
	for _, member in floor.Members do
		best = math.max(best, skillValue(member, id))
	end
	return best
end

-- Works out everything skills change on a layer. Call when someone steps on
-- or off it, or learns something.
local function applySkills(floor: Floor)
	if not floor.Open then
		return
	end
	local buff = floor.Defense.Buff
	buff.Damage = 1 + crewValue(floor, "TurretDamage")
	buff.Rate = 1 + crewValue(floor, "TurretRate")
	buff.Range = 1 + crewValue(floor, "TurretRange")
	buff.Armor = 1 - crewValue(floor, "TurretArmor")
	buff.Draw = 1 - crewValue(floor, "TurretDraw")
	floor.Raid.BountyScale = 1 + crewValue(floor, "Bounty")
	floor.Raid.ExtraDeaths = crewValue(floor, "ExtraDeath")
	floor.Robots.Speed = 1 + crewValue(floor, "RobotSpeed")
	floor.IncomeScale = 1 + crewValue(floor, "Income")
	for _, member in floor.Members do
		local seat = seats[member]
		local hands = seat and seat.Hands
		if hands then
			hands.HoldScale = 1 - skillValue(member, "HoldSpeed")
			hands.ExtraSlots = skillValue(member, "Carry")
			hands.Discount = 1 - skillValue(member, "Discount")
		end
		syncSkills(member)
		applyArmor(member, floor.Data)
	end
	refresh(floor)
end

-- Every kill on a layer counts for everyone standing on it
local function grantXp(floor: Floor, amount: number)
	for _, member in floor.Members do
		local seat = seats[member]
		local home = seat and seat.Home
		if home then
			local before = Config.SkillLevel(home.Data.SkillXp)
			home.Data.SkillXp += amount
			local after = Config.SkillLevel(home.Data.SkillXp)
			if after > before then
				notifyRemote:FireClient(member, `Level {after}! You have a skill point to spend. Press K.`, "good")
			end
			syncSkills(member)
		end
	end
end

local function openFloor(host: Player, data: DataService.PlayerData, canSave: boolean): Floor
	local plot = PlotService.Create(host)
	for slot, rack in data.Racks do
		PlotService.RenderRack(plot, slot, rack)
	end
	PlotService.RefreshPads(plot, data.Racks)
	PlotService.RenderStock(plot, data.Stock)
	for key, wheel in data.Wheels do
		PlotService.RenderWheel(plot, key, wheel)
	end
	PlotService.RefreshWheelPads(plot, data.Wheels)

	local record = Instance.new("Configuration")
	record.Name = tostring(plot.Index)
	record:SetAttribute("Index", plot.Index)
	record:SetAttribute("Host", host.UserId)
	record:SetAttribute("HostName", host.Name)

	local floor: Floor
	local function set(name: string, value: any)
		setAttr(floor, name, value)
	end
	local function tell(message: string, kind: string, only: Player?)
		notify(floor, message, kind, only)
	end
	local defense = TurretService.New(host, plot.Origin, plot.Model, data.Turrets, fx)
	floor = {
		Host = host,
		Data = data,
		Plot = plot,
		CanSave = canSave,
		Income = 0,
		Raid = nil :: any,
		Defense = defense,
		Robots = nil :: any,
		IncomeScale = 1,
		CrunchUntil = 0,
		Broker = nil :: any,
		Members = {},
		Attrs = {},
		Record = record,
		LastSave = 0,
		Open = true,
	}
	floor.Raid = GnomeService.Start({
		Set = set,
		Targets = function()
			return floor.Members
		end,
		Origin = plot.Origin,
		Parent = plot.Model,
		GetRacks = function()
			return data.Racks
		end,
		RacksChanged = function(slot)
			local seat = seats[floor.Members[1]]
			if seat and seat.Hands then
				BuildService.Render(seat.Hands, slot)
			elseif data.Racks[slot] then
				PlotService.RenderRack(plot, slot, data.Racks[slot])
			end
			refresh(floor)
		end,
		StorePart = function(partId)
			return storePart(floor, partId)
		end,
		AddCash = function(amount)
			data.Cash += amount
			refresh(floor)
		end,
		Notify = tell,
		Fx = fx,
		GetTurrets = function()
			return defense.Turrets
		end,
		DamageTurret = function(turret, amount)
			TurretService.Damage(defense, turret, amount)
		end,
		Killed = function(boss)
			grantXp(floor, if boss then Config.SkillRules.BossXp else 1)
		end,
		RaidEnded = function()
			TurretService.RepairAll(defense)
		end,
	})
	GnomeService.SetEasy(floor.Raid, data.Easy == true)
	TurretService.SetRaid(defense, floor.Raid)
	floor.Robots = RobotService.New({
		Plot = plot,
		Data = data,
		Defense = defense,
		Awake = function()
			return #floor.Members > 0
		end,
		RackChanged = function(slot)
			local seat = seats[floor.Members[1]]
			if seat and seat.Hands then
				BuildService.Render(seat.Hands, slot)
			elseif data.Racks[slot] then
				PlotService.RenderRack(plot, slot, data.Racks[slot])
			end
			refresh(floor)
		end,
		StockChanged = function()
			PlotService.RenderStock(plot, data.Stock)
			refresh(floor)
		end,
	})
	floor.Broker = BrokerService.Start({
		Set = set,
		Origin = plot.Origin,
		Parent = plot.Model,
		IsCalm = function()
			return floor.Raid.State == "Calm" and floor.Raid.Count <= 0 and #floor.Members > 0
		end,
		GetLevel = function()
			return data.MatrixLevel
		end,
		GetCash = function()
			return data.Cash
		end,
		TakeCash = function(amount)
			data.Cash -= amount
			refresh(floor)
		end,
		Deliver = function(partId)
			return storePart(floor, partId)
		end,
		Notify = tell,
	})
	floors[floor] = true
	updateRecord(floor)
	record.Parent = floorRecords
	return floor
end

-- Step onto a layer: its numbers on your HUD, its gear in your hands
local function enter(seat: Seat, floor: Floor)
	local player = seat.Player
	table.insert(floor.Members, player)
	seat.Floor = floor
	player:SetAttribute("PlotOrigin", floor.Plot.Origin.Position)
	player:SetAttribute("FloorOwner", floor.Host.UserId)
	player:SetAttribute("OnFloor", floor.Plot.Index)
	player:SetAttribute("Grabbed", 0)
	for name, value in floor.Attrs do
		player:SetAttribute(name, value)
	end
	local hands = BuildService.New(player, floor.Plot, floor.Data, {
		Changed = function()
			refresh(floor)
		end,
		Notify = function(message, kind)
			notifyRemote:FireClient(player, message, kind)
		end,
		HoldDone = function(key, again, message, ok)
			holdRemote:FireClient(player, key, again, message, ok)
		end,
		GotWeapon = function(id)
			local data = floor.Data
			if not table.find(data.Weapons, id) then
				table.insert(data.Weapons, id)
			end
			seat.Weapon = id
			if player == floor.Host then
				data.Weapon = id
			end
			giveWeapon(player, data)
		end,
		GotRobot = function(id)
			local data = floor.Data
			if not table.find(data.Robots, id) then
				table.insert(data.Robots, id)
			end
			RobotService.Add(floor.Robots, id, true)
		end,
	})
	hands.Defense = floor.Defense
	seat.Hands = hands
	applySkills(floor)
end

-- Step off it: whatever you were carrying stays behind on its pallet
local function leave(seat: Seat)
	local floor, hands = seat.Floor, seat.Hands
	seat.Floor = nil
	seat.Hands = nil
	if hands then
		BuildService.Stop(hands)
		PlotService.RenderCarry(seat.Player.Character, {})
	end
	if floor then
		local at = table.find(floor.Members, seat.Player)
		if at then
			table.remove(floor.Members, at)
		end
		if floor.Open then
			PlotService.RenderStock(floor.Plot, floor.Data.Stock)
			applySkills(floor)
		end
	end
end

-- Stand the player's character on their layer and kit it out
local function place(seat: Seat, atElevator: boolean)
	local floor, hands = seat.Floor, seat.Hands
	local player = seat.Player
	local character = player.Character
	if not floor or not hands or not character then
		return
	end
	character:PivotTo(if atElevator then PlotService.ElevatorCFrame(floor.Plot) else PlotService.SpawnCFrame(floor.Plot))
	giveWeapon(player, floor.Data)
	applyArmor(player, floor.Data)
	BuildService.OnCharacter(hands, character)
end

local function sendTo(seat: Seat, floor: Floor, atElevator: boolean)
	leave(seat)
	enter(seat, floor)
	place(seat, atElevator)
end

-- Shuts a layer down. Partners are sent back to their own; the caller saves.
local function closeFloor(floor: Floor)
	if not floor.Open then
		return
	end
	BrokerService.Stop(floor.Broker)
	RobotService.Stop(floor.Robots) -- a crate on a robot's back goes home to the pallet
	GnomeService.Stop(floor.Raid) -- hands stolen GPUs back before saving
	for _, member in table.clone(floor.Members) do
		local seat = seats[member]
		if seat then
			local home = seat.Home
			if member ~= floor.Host and home and home.Open then
				notifyRemote:FireClient(member, `{floor.Host.Name}'s layer is gone. Back to your own.`, "alert")
				sendTo(seat, home, true)
			else
				leave(seat) -- carried parts go back on the pallet
			end
		end
	end
	floor.Open = false
	floors[floor] = nil
	floor.Record:Destroy()
	TurretService.Stop(floor.Defense)
	PlotService.Destroy(floor.Plot)
end

local function saveFloor(floor: Floor): boolean
	if not floor.CanSave then
		return false
	end
	floor.LastSave = os.clock()
	return DataService.Save(floor.Host, floor.Data)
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

function actions.BuyPallet(session)
	if not BuildService.AtDesk(session.Hands) then
		return false, "Upgrades are bought at the computer"
	end
	return BuildService.BuyPallet(session.Hands)
end

function actions.BuyPermit(session)
	if not BuildService.AtDesk(session.Hands) then
		return false, "Upgrades are bought at the computer"
	end
	local permit = Config.TurretPermits[session.Data.PermitTier + 1]
	if not permit then
		return false, "Already maxed out!"
	end
	if permit.Level > session.Data.MatrixLevel then
		return false, `Locked. The Matrix wants more from you first (level {permit.Level})`
	end
	local ok, err = spend(session, permit.Cost)
	if not ok then
		return false, err
	end
	session.Data.PermitTier = permit.Tier
	return true, `{permit.Name} approved: up to {permit.Max} turrets`
end

function actions.Trash(session)
	return BuildService.Trash(session.Hands)
end

-- Bring the next raid in now, for part of the income the wait would have paid
function actions.SkipRaid(session)
	local remaining = GnomeService.CallEarly(session.Raid)
	if not remaining then
		return false, "Nothing to skip right now"
	end
	local bonus = math.floor(session.Floor.Income * remaining * Config.SkipRaid.Share)
	session.Data.Cash += bonus
	notify(session.Floor, `{session.Player.DisplayName} called the gnomes in early: +{Format.Money(bonus)}`, "good")
	return true, nil
end

-- Normal or Easy for the whole layer; anyone on it can flip it, but not mid-raid
function actions.Difficulty(session, slot)
	local easy = slot == "Easy"
	local floor = session.Floor
	if floor.Data.Easy == easy then
		return true, nil
	end
	if not GnomeService.SetEasy(floor.Raid, easy) then
		return false, "Not while the gnomes are here. Change it between raids."
	end
	floor.Data.Easy = easy
	if easy then
		notify(floor, `{session.Player.DisplayName} set this layer to EASY: softer raids, but GPUs earn {math.floor(Config.Difficulty.Easy.Income * 100)}% and gnomes pay {math.floor(Config.Difficulty.Easy.Bounty * 100)}%.`, "good")
	else
		notify(floor, `{session.Player.DisplayName} set this layer to NORMAL. Full pay, full gnomes.`, "alert")
	end
	return true, nil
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
	local maxTurrets = Config.TurretPermits[session.Data.PermitTier].Max
	if TurretService.Count(session.Defense) >= maxTurrets then
		return false, `Turret limit reached ({maxTurrets}). A bigger permit at the computer allows more.`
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
	local root = session.Player.Character and session.Player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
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

function actions.ManTurret(session, id)
	return TurretService.Operate(session.Defense, session.Player, id)
end

function actions.LeaveTurret(session)
	TurretService.Release(session.Defense, session.Player)
	return true, nil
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

function actions.BuySkill(session, id)
	local skill = Config.GetSkill(id)
	local home = session.Seat.Home
	if not skill or not home then
		return false, "No such skill"
	end
	local owned = home.Data.Skills
	if table.find(owned, skill.Id) then
		return false, "You already know that"
	end
	if Config.SkillLevel(home.Data.SkillXp) - #owned < 1 then
		return false, "No skill points. Kill gnomes to earn more."
	end
	local inTree = 0
	for _, other in owned do
		if (Config.GetSkill(other) :: Config.Skill).Tree == skill.Tree then
			inTree += 1
		end
	end
	if inTree < skill.Needs then
		return false, `Learn {skill.Needs - inTree} more above it first`
	end
	table.insert(owned, skill.Id)
	applySkills(session.Floor)
	return true, `Learned {skill.Name}!`
end

function actions.ResetSkills(session)
	local home = session.Seat.Home
	if not home then
		return false, "Nothing to reset"
	end
	if session.Raid.State == "Active" then
		return false, "Not in the middle of a raid"
	end
	table.clear(home.Data.Skills)
	applySkills(session.Floor)
	return true, "Skills reset. Your points are back."
end

-- Take out another of the layer's guns (F cycles through them)
function actions.EquipWeapon(session, id)
	local weapon = Config.GetWeapon(id)
	if not weapon or not table.find(session.Data.Weapons, weapon.Id) then
		return false, "You don't own that gun"
	end
	session.Seat.Weapon = weapon.Id
	if session.Player == session.Floor.Host then
		session.Data.Weapon = weapon.Id
	end
	giveWeapon(session.Player, session.Data)
	return true, weapon.Name
end

function actions.BrokerBuy(session, index)
	return BrokerService.Buy(session.Broker, index, session.Player)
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
	for _, member in session.Floor.Members do
		applyArmor(member, session.Data)
	end
	return true, `Suited up in {armor.Name}! ({armor.MaxHealth} HP)`
end

-- ── Elevator, saving, starting over ──────────────────────────────────────

-- Co-op is by invitation: you ask at the elevator, and the layer's host has to
-- say yes before the doors close.
type Request = { Target: Floor, Expires: number }
local requests: { [Player]: Request } = {}

local function mayEnter(player: Player, floor: Floor): (boolean, string?)
	if floor.Host == player then
		return true
	end
	if #floor.Members >= Config.Elevator.MaxCrew then
		return false, "That layer is full"
	end
	return true
end

local function atElevator(player: Player, floor: Floor): BasePart?
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid or humanoid.Health <= 0 then
		return nil
	end
	if (root.Position - PlotService.ElevatorCFrame(floor.Plot).Position).Magnitude > Config.Elevator.Reach + 8 then
		return nil
	end
	return root
end

-- Doors close, music plays, and half way through you change layers
local function startRide(seat: Seat, goal: Floor): boolean
	local player, from, hands = seat.Player, seat.Floor, seat.Hands
	local root = if from then atElevator(player, from) else nil
	if seat.Riding or not from or not hands or not root or from == goal then
		return false
	end
	local seconds = Config.Elevator.RideSeconds
	seat.Riding = true
	BuildService.StopHold(hands)
	local shield = Instance.new("ForceField")
	shield.Visible = false
	shield.Parent = player.Character
	root.Anchored = true
	fxRemote:FireClient(player, "Ride", from.Plot.Index, goal.Plot.Index, seconds, goal.Host.Name)
	task.delay(seconds * 0.5, function()
		if seats[player] ~= seat or seat.Floor ~= from then
			return
		end
		if goal.Open and mayEnter(player, goal) then
			sendTo(seat, goal, true)
			if goal.Host ~= player then
				notify(goal, `{player.Name} stepped out of the elevator. You share this datacenter now.`, "good")
			elseif seat.Home == goal then
				notifyRemote:FireClient(player, "Home again.", "good")
			end
		else
			notifyRemote:FireClient(player, "The elevator shudders and comes back. That layer is closed.", "bad")
		end
	end)
	task.delay(seconds, function()
		seat.Riding = false
		shield:Destroy()
		if root.Parent then
			root.Anchored = false
		end
	end)
	return true
end

-- The elevator: slot is the user id of the layer's host. Home is always a
-- straight ride; anyone else's layer is a request its host has to accept.
function actions.Ride(session, hostId)
	local seat, player, from = session.Seat, session.Player, session.Floor
	if seat.Riding then
		return false, nil
	end
	local target: Floor? = nil
	for floor in floors do
		if tostring(floor.Host.UserId) == hostId then
			target = floor
		end
	end
	if not target then
		return false, "That layer is gone"
	end
	if target == from then
		return false, "You're already on that layer"
	end
	if not atElevator(player, from) then
		return false, "Step into the elevator first"
	end
	local ok, why = mayEnter(player, target)
	if not ok then
		return false, why
	end
	local host = target.Host
	if host == player or host.UserId < 0 then -- (Studio's stand-in neighbours wave everyone in)
		requests[player] = nil
		return startRide(seat, target), nil
	end
	local pending = requests[player]
	if pending and pending.Target == target and os.clock() < pending.Expires then
		return false, `Still waiting for {host.Name} to answer`
	end
	requests[player] = { Target = target, Expires = os.clock() + Config.Elevator.AskSeconds }
	fxRemote:FireClient(host, "JoinAsk", player.UserId, player.Name, Config.Elevator.AskSeconds)
	return true, `Asked {host.Name} to let you in. Stay in the elevator...`
end

-- The host's answer to a join request: slot is the asker's user id, extra "Yes" or "No"
function actions.Answer(session, guestId, answer)
	local host, home = session.Player, session.Seat.Home
	local guest: Player? = nil
	for asker, request in requests do
		if tostring(asker.UserId) == guestId and request.Target == home then
			guest = asker
		end
	end
	local request = if guest then requests[guest] else nil
	local seat = if guest then seats[guest] else nil
	if not guest or not request or not seat or not home then
		return false, "They stopped waiting"
	end
	requests[guest] = nil
	if answer ~= "Yes" then
		notifyRemote:FireClient(guest, `{host.Name} said no.`, "bad")
		return true, `Turned {guest.Name} away`
	end
	if os.clock() > request.Expires then
		return false, "They stopped waiting"
	end
	local ok, why = mayEnter(guest, home)
	if not ok then
		notifyRemote:FireClient(guest, why or "That layer is closed", "bad")
		return false, why
	end
	if not startRide(seat, home) then
		notifyRemote:FireClient(guest, `{host.Name} said yes, but you had left the elevator. Ask again from inside.`, "bad")
		return false, `{guest.Name} walked away from the elevator`
	end
	return true, `{guest.Name} is on the way up`
end

-- The host sends every partner back to their own layer
function actions.Dismiss(session)
	local home = session.Seat.Home
	if not home then
		return false, "Bad request"
	end
	local sent = 0
	for _, member in table.clone(home.Members) do
		local seat = seats[member]
		if member ~= home.Host and seat and seat.Home and seat.Home.Open and not seat.Riding then
			notifyRemote:FireClient(member, `{home.Host.Name} sent you home.`, "alert")
			sendTo(seat, seat.Home, true)
			sent += 1
		end
	end
	if sent == 0 then
		return false, "There is nobody to send home"
	end
	return true, "Your layer is yours alone again"
end

function actions.Save(session)
	local home = session.Seat.Home
	if not home or home ~= session.Floor then
		return false, "Only its owner can save this layer. Your own is saved on your own."
	end
	if not home.CanSave then
		return false, "Saving is unavailable in this session"
	end
	if os.clock() - home.LastSave < 6 then
		return false, "Just saved. Give it a few seconds."
	end
	if saveFloor(home) then
		return true, "Progress saved."
	end
	return false, "The save didn't go through. Try again."
end

local resetFloor: (Seat) -> ()

-- Starting over: everything on your layer is wiped. The client asks twice.
function actions.Reset(session, confirm)
	local home = session.Seat.Home
	if not home or home ~= session.Floor then
		return false, "You can only reset your own layer, from your own layer"
	end
	if confirm ~= "RESET" or session.Seat.Riding then
		return false, "Bad request"
	end
	task.defer(resetFloor, session.Seat)
	return true, "Wiping everything..."
end

function resetFloor(seat: Seat)
	local player, old = seat.Player, seat.Home
	if not old or not old.Open or seats[player] ~= seat then
		return
	end
	local canSave = old.CanSave
	closeFloor(old)
	local fresh = openFloor(player, DataService.Default(), canSave)
	seat.Home = fresh
	player:SetAttribute("HomeFloor", fresh.Plot.Index)
	enter(seat, fresh)
	place(seat, false)
	task.spawn(saveFloor, fresh)
	notifyRemote:FireClient(player, "Progress reset. One rack, a little cash, and the gnomes don't know you yet.", "alert")
end

local prestigeFloor: (Seat) -> ()

-- Rebooting reality: the layer starts over, the player comes back one prestige higher
function actions.Prestige(session, confirm)
	local home = session.Seat.Home
	if not home or home ~= session.Floor then
		return false, "You can only reboot your own layer, from your own layer"
	end
	if confirm ~= "REBOOT" or session.Seat.Riding then
		return false, "Bad request"
	end
	local data = home.Data
	local nxt = Config.Prestige[(data.Prestige or 0) + 1]
	if not nxt then
		return false, "There is nothing above this."
	elseif data.MatrixLevel < #Config.MatrixLevels then
		return false, `The Matrix has to let you all the way in first (level {#Config.MatrixLevels}).`
	elseif home.Raid.State == "Active" then
		return false, "Not while the gnomes are here."
	elseif data.Cash < nxt.Cost then
		return false, `Need {Format.Money(nxt.Cost)}`
	end
	task.defer(prestigeFloor, session.Seat)
	return true, "Rebooting reality..."
end

function prestigeFloor(seat: Seat)
	local player, old = seat.Player, seat.Home
	if not old or not old.Open or seats[player] ~= seat then
		return
	end
	local level = (old.Data.Prestige or 0) + 1
	local info = Config.Prestige[level]
	if not info or old.Data.Cash < info.Cost or old.Raid.State == "Active" then
		return
	end
	local canSave = old.CanSave
	local data = DataService.Default()
	data.Prestige = level
	data.Skills = table.clone(old.Data.Skills) -- what you have learned is yours to keep
	data.SkillXp = old.Data.SkillXp
	data.Easy = old.Data.Easy
	closeFloor(old)
	local fresh = openFloor(player, data, canSave)
	seat.Home = fresh
	player:SetAttribute("HomeFloor", fresh.Plot.Index)
	player:SetAttribute("Prestige", level)
	enter(seat, fresh)
	place(seat, false)
	if player.Character then
		PrestigeService.Dress(player.Character, level)
	end
	task.spawn(saveFloor, fresh)
	notifyRemote:FireAllClients(`{player.DisplayName} rebooted reality: PRESTIGE {level}, {string.upper(info.Name)}. Reward: {info.Reward}.`, "good")
end

actionRemote.OnServerInvoke = function(player: Player, actionName: any, slot: any, extra: any)
	local session = sessionOf(player)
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
	if now - session.Seat.LastAction < 0.1 then
		return false, nil
	end
	session.Seat.LastAction = now

	local ok, message = handler(session, slot, extra)
	if ok then
		refresh(session.Floor)
	end
	return ok, message
end

local function onCharacter(player: Player, character: Model)
	local seat = seats[player]
	if not seat then
		return
	end
	character:WaitForChild("HumanoidRootPart", 5)
	task.wait()
	player:WaitForChild("Backpack", 5)
	place(seat, false)
end

local function onPlayerAdded(player: Player)
	local data, canSave = DataService.Load(player)
	if not player.Parent then
		return -- left while loading
	end
	if not canSave then
		warn(`[Data] {player.Name}'s progress will not be saved this session.`)
	end

	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats"
	local cashValue = Instance.new("NumberValue")
	cashValue.Name = "Cash"
	cashValue.Parent = leaderstats
	leaderstats.Parent = player

	local home = openFloor(player, data, canSave)
	local seat: Seat = {
		Player = player,
		Home = home,
		Floor = nil,
		Hands = nil,
		CashValue = cashValue,
		LastAction = 0,
		LastShot = 0,
		Riding = false,
		Cooldowns = {},
		OverdriveUntil = 0,
		RallyUntil = 0,
	}
	seats[player] = seat
	player:SetAttribute("HomeFloor", home.Plot.Index)
	player:SetAttribute("Prestige", data.Prestige or 0) -- theirs, whichever layer they stand on
	enter(seat, home)

	local died = false
	player.CharacterAdded:Connect(function(character)
		-- back from the dead: gnome hits can't touch you for a while
		if died then
			died = false
			local shield = Instance.new("ForceField")
			shield.Name = "RespawnShield"
			shield.Parent = character
			task.delay(Config.RespawnShield, function()
				shield:Destroy()
			end)
		end
		local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
		task.defer(function()
			-- once the rest of the character is in: whatever their prestige has earned
			character:WaitForChild("Head", 10)
			if character.Parent then
				PrestigeService.Dress(character, (player:GetAttribute("Prestige") :: number?) or 0)
			end
		end)
		if humanoid then
			humanoid.Died:Connect(function()
				died = true
				local hands = seat.Hands
				if hands then
					BuildService.StopHold(hands)
					BuildService.DropCable(hands)
				end
				-- one death too many in a raid and the gnomes win it
				local floor = seat.Floor
				if floor and floor.Open and GnomeService.PlayerDied(floor.Raid) then
					local fine = math.floor(math.max(floor.Data.Cash, 0) * Config.Rout.Fine)
					floor.Data.Cash -= fine
					notify(floor, `OVERRUN! The gnomes take the floor, and {Format.Money(fine)} on their way out.`, "alert")
					refresh(floor)
				end
				task.wait(Players.RespawnTime)
				if player.Parent and seats[player] == seat then
					player:LoadCharacter()
				end
			end)
		end
		onCharacter(player, character)
	end)
	player:LoadCharacter()
end

Players.CharacterAutoLoads = false

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

Players.PlayerRemoving:Connect(function(player)
	local seat = seats[player]
	if not seat then
		return
	end
	requests[player] = nil
	leave(seat) -- off whichever layer they were on
	local home = seat.Home
	if home then
		closeFloor(home)
	end
	seats[player] = nil
	if home then
		saveFloor(home)
	end
end)

game:BindToClose(function()
	local pending = 0
	for floor in floors do
		GnomeService.Stop(floor.Raid)
		for _, member in floor.Members do
			local seat = seats[member]
			if seat and seat.Hands then
				BuildService.Stop(seat.Hands)
			end
		end
		pending += 1
		task.spawn(function()
			saveFloor(floor)
			pending -= 1
		end)
	end
	local deadline = os.clock() + 25
	while pending > 0 and os.clock() < deadline do
		task.wait(0.1)
	end
end)

holdRemote.OnServerEvent:Connect(function(player: Player, command: any, action: any, slot: any, bay: any)
	local seat = seats[player]
	local hands = seat and seat.Hands
	if not seat or not hands or seat.Riding then
		return
	end
	if command == "Start" then
		BuildService.StartHold(hands, action, slot, bay)
	else
		BuildService.StopHold(hands)
	end
end)

fireRemote.OnServerEvent:Connect(function(player: Player, aim: any, claimed: any)
	local seat = seats[player]
	local floor = seat and seat.Floor
	if not seat or not floor or seat.Riding then
		return
	end
	local base = Config.GetWeapon(seat.Weapon) or Config.Weapons[1]
	local now = os.clock()
	local overdrive = now < seat.OverdriveUntil
	local rate = base.FireRate * (1 + skillValue(player, "GunRate")) * (if overdrive then (Config.GetSkill("Overdrive") :: Config.Skill).Value else 1)
	if now - seat.LastShot < 0.8 / rate then
		return
	end
	seat.LastShot = now
	-- the gun as this player's skills make it
	local weapon = table.clone(base)
	weapon.Damage *= (1 + skillValue(player, "GunDamage") + skillValue(player, "GunDamage2")) * Config.GetDifficulty(floor.Data.Easy).GunDamage
	if overdrive then
		weapon.Damage *= Config.SkillRules.OverdriveDamage
	end
	local crit = skillValue(player, "Crit")
	if crit > 0 and math.random() < crit then
		weapon.Damage *= Config.SkillRules.CritDamage
	end
	weapon.Range *= 1 + skillValue(player, "GunRange")
	local execute = skillValue(player, "Execute")
	local from, to = CombatService.Fire({ Player = player, Weapon = weapon, Raid = floor.Raid, Execute = if execute > 0 then execute else nil }, aim, claimed)
	if from and to then
		fxRemote:FireAllClients("Tracer", player, from, to, weapon.Color, weapon.Splash)
	end
end)

-- Abilities
local function flatNear(a: Vector3, b: Vector3, radius: number): boolean
	return ((a - b) * Vector3.new(1, 0, 1)).Magnitude <= radius
end

abilityRemote.OnServerEvent:Connect(function(player: Player, id: any, point: any)
	local seat = seats[player]
	local floor = seat and seat.Floor
	local skill = Config.GetSkill(id)
	if not seat or not floor or seat.Riding or not skill or not skill.Ability or skillValue(player, skill.Id) == 0 then
		return
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not humanoid or humanoid.Health <= 0 or not root then
		return
	end
	local now = os.clock()
	if now < (seat.Cooldowns[skill.Id] or 0) then
		return
	end
	local here = root.Position
	local duration, radius = skill.Duration or 0, skill.Radius or 0
	if skill.Id == "Frag" then
		if typeof(point) ~= "Vector3" or point.X ~= point.X or point.Y ~= point.Y or point.Z ~= point.Z then
			return
		end
		local offset = point - here
		if offset.Magnitude > 110 then
			point = here + offset.Unit * 110
		end
		local gun = Config.GetWeapon(seat.Weapon) or Config.Weapons[1]
		local damage = gun.Damage * (1 + skillValue(player, "GunDamage") + skillValue(player, "GunDamage2")) * skill.Value * Config.GetDifficulty(floor.Data.Easy).GunDamage
		local raid = floor.Raid
		fx("Shell", here + Vector3.new(0, 2, 0), point, 0.6, radius)
		task.delay(0.6, function()
			if floor.Open then
				GnomeService.DamageArea(raid, point, radius, damage)
				fx("Boom", point, radius)
			end
		end)
	elseif skill.Id == "Overdrive" then
		seat.OverdriveUntil = now + duration
		player:SetAttribute("OverdriveUntil", Workspace:GetServerTimeNow() + duration)
	elseif skill.Id == "FieldRepair" then
		for _, t in floor.Defense.Turrets do
			if flatNear(t.Position, here, radius) then
				TurretService.Repair(floor.Defense, t, t.MaxHealth * skill.Value)
			end
		end
	elseif skill.Id == "Overclock" then
		floor.Defense.OverclockUntil = now + duration
	elseif skill.Id == "Crunch" then
		floor.CrunchUntil = now + duration
		refresh(floor)
		task.delay(duration + 0.05, refresh, floor)
	elseif skill.Id == "Lockdown" then
		floor.Raid.LockedUntil = now + duration
	elseif skill.Id == "Rally" then
		for _, member in floor.Members do
			local other = seats[member]
			local body = member.Character
			local otherRoot = body and body:FindFirstChild("HumanoidRootPart") :: BasePart?
			local otherHumanoid = body and body:FindFirstChildOfClass("Humanoid")
			if other and otherRoot and otherHumanoid and otherHumanoid.Health > 0 and flatNear(otherRoot.Position, here, radius) then
				otherHumanoid.Health = otherHumanoid.MaxHealth
				other.RallyUntil = now + duration
				applyArmor(member, floor.Data)
				task.delay(duration + 0.05, function()
					if seats[member] == other and other.Floor then
						applyArmor(member, other.Floor.Data)
					end
				end)
			end
		end
	elseif skill.Id == "Stasis" then
		for _, g in floor.Raid.Gnomes do
			if g.Alive and flatNear(g.Root.Position, here, radius) then
				GnomeService.Chill(g, skill.Value, duration)
			end
		end
		fx("Blink", here, here + Vector3.new(0, 6, 0))
	end
	local cooldown = skill.Cooldown or 10
	seat.Cooldowns[skill.Id] = now + cooldown
	player:SetAttribute("Cd_" .. skill.Id, Workspace:GetServerTimeNow() + cooldown)
	notify(floor, `{player.Name} used {skill.Name}!`, "good")
end)

-- Warden passives: healing and the cold that follows them around
task.spawn(function()
	local cold = Config.GetSkill("ColdAura") :: Config.Skill
	local medic = Config.GetSkill("Medic") :: Config.Skill
	while true do
		task.wait(1)
		local now = os.clock()
		for player, seat in seats do
			local floor = seat.Floor
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if not floor or not floor.Open or not humanoid or humanoid.Health <= 0 or not root then
				continue
			end
			local regen = skillValue(player, "Regen")
			if regen > 0 then
				humanoid.Health = math.min(humanoid.Health + humanoid.MaxHealth * regen, humanoid.MaxHealth)
			end
			if skillValue(player, "Medic") > 0 then
				for _, member in floor.Members do
					local body = member.Character
					local otherRoot = body and body:FindFirstChild("HumanoidRootPart") :: BasePart?
					local otherHumanoid = body and body:FindFirstChildOfClass("Humanoid")
					if member ~= player and otherRoot and otherHumanoid and otherHumanoid.Health > 0 and flatNear(otherRoot.Position, root.Position, medic.Radius or 30) then
						otherHumanoid.Health = math.min(otherHumanoid.Health + otherHumanoid.MaxHealth * medic.Value, otherHumanoid.MaxHealth)
					end
				end
			end
			if skillValue(player, "ColdAura") > 0 then
				local factor = 1 - cold.Value
				for _, g in floor.Raid.Gnomes do
					-- never thaw a gnome something colder already has hold of
					if g.Alive and flatNear(g.Root.Position, root.Position, cold.Radius or 25) and (now >= g.ChillUntil or g.ChillFactor >= factor) then
						GnomeService.Chill(g, factor, 1.6)
					end
				end
			end
		end
	end
end)

-- A layer with nobody on it sleeps: no income, and its raid clock stands still
task.spawn(function()
	while true do
		task.wait(Config.TickSeconds)
		for floor in floors do
			if floor.Income > 0 and #floor.Members > 0 then
				floor.Data.Cash += floor.Income * Config.TickSeconds
				refresh(floor)
			else
				updateRecord(floor)
			end
		end
	end
end)

task.spawn(function()
	while true do
		task.wait(Config.AutosaveSeconds)
		for floor in floors do
			task.spawn(saveFloor, floor)
		end
	end
end)

aimRemote.OnServerEvent:Connect(function(player: Player, point: any, trigger: any)
	local seat = seats[player]
	local floor = seat and seat.Floor
	if floor and floor.Open then
		TurretService.Aim(floor.Defense, player, point, trigger)
	end
end)

-- ── Weather ──────────────────────────────────────────────────────────────
-- Special waves are rolled once for the whole server: while one hangs over the
-- warehouse, every layer's raids are that wave.

local function setWeather(wave: Config.Wave?)
	local before = workspace:GetAttribute("WorldWave")
	local id = if wave then wave.Id else ""
	GnomeService.SetWorldWave(if wave then wave.Id else nil)
	workspace:SetAttribute("WorldWave", id)
	if id == before then
		return
	end
	for floor in floors do
		if wave then
			notify(floor, `{wave.Name} hangs over every layer. Raids won't be ordinary until it passes.`, "alert")
		else
			notify(floor, "The air clears on every layer. Raids are ordinary again.", "good")
		end
	end
end

workspace:SetAttribute("WorldWave", "")
task.spawn(function()
	local rng = Random.new()
	local dry = 0 -- clear rolls in a row
	local last: Config.Wave? = nil
	while true do
		task.wait(Config.WaveRules.Every)
		local wave: Config.Wave? = nil
		if dry >= Config.WaveRules.MaxDry or rng:NextNumber() < Config.WaveRules.Chance then
			-- a different one from the last, so they don't feel samey
			repeat
				wave = Config.Waves[rng:NextInteger(1, #Config.Waves)]
			until wave ~= last or #Config.Waves < 2
			last = wave
			dry = 0
		else
			dry += 1
		end
		setWeather(wave)
	end
end)

if game:GetService("RunService"):IsStudio() then
	local debug = Instance.new("BindableFunction")
	debug.Name = "TycoonDebug"
	debug.OnInvoke = function(command: string, value: any)
		local player = Players:GetPlayers()[1]
		local session = player and sessionOf(player)
		if not session then
			return "no session"
		end
		if command == "Weather" then
			-- the server-wide special wave, by id (nothing: clear skies)
			setWeather(Config.GetWave(if value then tostring(value) else nil))
			return "ok"
		elseif command == "Layer" then
			-- a stand-in neighbour's layer to ride the elevator to (it lets anyone in)
			local host: any = { UserId = -(tonumber(value) or 1), Name = "Neighbour" .. tostring(value or 1) }
			local data = DataService.Default()
			data.Cash = 5000
			local floor = openFloor(host, data, false)
			return floor.Plot.Index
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
			-- a special wave by id (BloodMoon, Blackout, GoldRush, Swarm, Titans, Undermined, Glitch, AirRaid), in a few seconds
			GnomeService.ForceWave(session.Raid, tostring(value))
			session.Raid.NextAt = os.clock() + 3
		elseif command == "Broker" then
			return BrokerService.Arrive(session.Broker)
		elseif command == "Xp" then
			grantXp(session.Floor, tonumber(value) or 100)
		elseif command == "Robots" then
			for _, robot in Config.Robots do
				if not table.find(session.Data.Robots, robot.Id) then
					table.insert(session.Data.Robots, robot.Id)
					RobotService.Add(session.Floor.Robots, robot.Id, true)
				end
			end
		elseif command == "Stock" then
			-- a crate of the named part onto the pallet
			storePart(session.Floor, tostring(value))
		elseif command == "Hurt" then
			-- every turret down to this share of its health (0 knocks them out)
			for _, t in session.Defense.Turrets do
				TurretService.Damage(session.Defense, t, t.MaxHealth * (1 - (tonumber(value) or 0.5)))
			end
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
		elseif command == "Prestige" then
			-- wear this prestige level (0-10) without rebooting anything
			local level = math.clamp(tonumber(value) or 0, 0, #Config.Prestige)
			local seat = session.Seat
			if seat.Home then
				seat.Home.Data.Prestige = level
			end
			session.Player:SetAttribute("Prestige", level)
			if session.Player.Character then
				PrestigeService.Dress(session.Player.Character, level)
			end
			giveWeapon(session.Player, session.Data)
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
		elseif command == "Clear" then
			-- every gnome on the layer drops dead
			for _, g in table.clone(session.Raid.Gnomes) do
				GnomeService.Damage(session.Raid, g, math.huge)
			end
		end
		refresh(session.Floor)
		return "ok"
	end
	debug.Parent = game:GetService("ServerStorage")
end
