--!strict
-- Mr. Nil: a tall man in a suit who is sometimes standing by your deliveries
-- when the gnomes are quiet. He sells a few crates from the *next* Matrix
-- level at a steep discount, in small numbers, and is gone again before long.

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Format)

local K = Config.Broker

export type Offer = { Id: string, Price: number, Full: number, Left: number }

export type Hooks = {
	Set: (name: string, value: any) -> (), -- a HUD value for everyone on this layer
	Origin: CFrame,
	Parent: Instance,
	IsCalm: () -> boolean, -- no raid running or about to
	GetLevel: () -> number,
	GetCash: () -> number,
	TakeCash: (amount: number) -> (),
	Deliver: (partId: string) -> boolean, -- crate onto the pallet; false if it's full
	Notify: (message: string, kind: string) -> (),
}

export type Broker = {
	Hooks: Hooks,
	Model: Model?,
	Offers: { Offer },
	LeaveAt: number,
	Running: boolean,
	Rng: Random,
}

local BrokerService = {}

local SUIT = Color3.fromRGB(44, 52, 64)
local SKIN = Color3.fromRGB(214, 200, 188)
local HAIR = Color3.fromRGB(40, 38, 36)

local function block(model: Model, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = model
	return p
end

-- A head taller than you, very straight, briefcase in hand. Faces -Z.
local function build(base: CFrame): Model
	local model = Instance.new("Model")
	model.Name = "Mr. Nil"
	local torso = block(model, Vector3.new(1.9, 2.5, 0.95), base * CFrame.new(0, 4.55, 0), SUIT)
	torso.Name = "Torso"
	model.PrimaryPart = torso
	for _, x in { -0.48, 0.48 } do
		block(model, Vector3.new(0.8, 3.3, 0.8), base * CFrame.new(x, 1.65, 0), SUIT:Lerp(Color3.new(0, 0, 0), 0.15))
		block(model, Vector3.new(0.85, 0.3, 1.2), base * CFrame.new(x, 0.15, -0.2), Color3.fromRGB(15, 15, 16))
	end
	-- Shirt, tie, lapels
	block(model, Vector3.new(0.6, 1.5, 0.06), base * CFrame.new(0, 4.95, -0.48), Color3.fromRGB(235, 235, 232))
	block(model, Vector3.new(0.2, 1.3, 0.06), base * CFrame.new(0, 4.9, -0.51), Color3.fromRGB(90, 40, 120))
	for _, x in { -1, 1 } do
		block(model, Vector3.new(0.3, 1.5, 0.08), base * CFrame.new(x * 0.42, 5, -0.5) * CFrame.Angles(0, 0, math.rad(x * 12)), SUIT:Lerp(Color3.new(0, 0, 0), 0.25))
		-- Arms hang dead straight
		block(model, Vector3.new(0.6, 2.6, 0.7), base * CFrame.new(x * 1.26, 4.45, 0), SUIT)
		block(model, Vector3.new(0.5, 0.55, 0.55), base * CFrame.new(x * 1.26, 2.9, 0), SKIN)
	end
	block(model, Vector3.new(0.6, 0.4, 0.6), base * CFrame.new(0, 5.95, 0), SKIN)
	local head = block(model, Vector3.new(1.15, 1.4, 1.2), base * CFrame.new(0, 6.8, 0), SKIN)
	head.Name = "Head"
	block(model, Vector3.new(1.2, 0.4, 1.25), base * CFrame.new(0, 7.45, 0.03), HAIR)
	block(model, Vector3.new(1.2, 0.8, 0.3), base * CFrame.new(0, 6.95, 0.5), HAIR)
	for _, x in { -0.27, 0.27 } do
		block(model, Vector3.new(0.2, 0.1, 0.05), base * CFrame.new(x, 6.95, -0.61), Color3.fromRGB(150, 255, 190), Enum.Material.Neon)
		block(model, Vector3.new(0.3, 0.07, 0.05), base * CFrame.new(x, 7.12, -0.61), HAIR)
	end
	block(model, Vector3.new(0.4, 0.05, 0.05), base * CFrame.new(0, 6.42, -0.61), Color3.fromRGB(120, 90, 90))
	-- Briefcase
	block(model, Vector3.new(0.4, 1.2, 1.7), base * CFrame.new(1.26, 2.05, 0), Color3.fromRGB(70, 46, 30), Enum.Material.Wood)
	block(model, Vector3.new(0.42, 0.12, 0.3), base * CFrame.new(1.26, 2.45, 0), Color3.fromRGB(210, 180, 80), Enum.Material.Metal)

	local hitbox = block(model, Vector3.new(3.4, 7.6, 2), base * CFrame.new(0, 3.8, 0), SUIT)
	hitbox.Name = "Hitbox"
	hitbox.Transparency = 1

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "Trade"
	prompt.ObjectText = "Mr. Nil"
	prompt.ActionText = "Hear his offer"
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = K.Reach
	prompt.RequiresLineOfSight = false
	prompt.Parent = torso

	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.fromOffset(220, 40)
	billboard.StudsOffset = Vector3.new(0, 2, 0)
	billboard.MaxDistance = 120
	billboard.Adornee = head
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextSize = 16
	label.TextColor3 = Color3.fromRGB(150, 255, 190)
	label.TextStrokeTransparency = 0.2
	label.Text = "MR. NIL\na limited offer"
	label.Parent = billboard
	billboard.Parent = head
	return model
end

local function publish(broker: Broker)
	local set = broker.Hooks.Set
	if broker.Model then
		set("BrokerOffers", HttpService:JSONEncode(broker.Offers))
		set("BrokerUntil", workspace:GetServerTimeNow() + math.max(broker.LeaveAt - os.clock(), 0))
	else
		set("BrokerOffers", "")
	end
end

-- What he has in the case today: a few things from one Matrix level ahead
local function stock(broker: Broker): { Offer }
	local level = math.min(broker.Hooks.GetLevel() + 1, #Config.MatrixLevels)
	local pool = {}
	for _, part in Config.Parts do
		if (part.Level or 0) == level and part.Cost > 0 and K.Kinds[part.Kind] then
			table.insert(pool, part)
		end
	end
	local offers = {}
	while #pool > 0 and #offers < K.Offers do
		local part = table.remove(pool, broker.Rng:NextInteger(1, #pool)) :: Config.Part
		local discount = broker.Rng:NextNumber(K.MinDiscount, K.MaxDiscount)
		local most = if part.Kind == "Gpu" then K.MaxGpus else K.MaxOther
		table.insert(offers, {
			Id = part.Id,
			Price = math.max(math.floor(part.Cost * (1 - discount)), 1),
			Full = part.Cost,
			Left = broker.Rng:NextInteger(1, most),
		})
	end
	return offers
end

local function leave(broker: Broker, message: string?)
	if not broker.Model then
		return
	end
	broker.Model:Destroy()
	broker.Model = nil
	table.clear(broker.Offers)
	publish(broker)
	if message then
		broker.Hooks.Notify(message, "bad")
	end
end

function BrokerService.Arrive(broker: Broker): boolean
	if broker.Model then
		return false
	end
	local offers = stock(broker)
	if #offers == 0 then
		return false
	end
	broker.Offers = offers
	broker.LeaveAt = os.clock() + K.Stay
	local model = build(broker.Hooks.Origin * CFrame.new(K.Spot))
	model.Parent = broker.Hooks.Parent
	CollectionService:AddTag(model, "Broker")
	broker.Model = model
	publish(broker)
	broker.Hooks.Notify("A man in a suit is standing by your deliveries. He was not there a moment ago.", "alert")
	return true
end

local function run(broker: Broker)
	local nextRoll = os.clock() + K.CheckEvery
	while broker.Running do
		task.wait(1)
		if not broker.Running then
			break
		end
		local now = os.clock()
		if broker.Model then
			if not broker.Hooks.IsCalm() then
				leave(broker, "The man in the suit is gone. He does not stay for gnomes.")
			elseif now >= broker.LeaveAt then
				leave(broker, "The man in the suit is gone.")
			end
			nextRoll = now + K.CheckEvery
		elseif now >= nextRoll then
			nextRoll = now + K.CheckEvery
			if broker.Hooks.IsCalm() and broker.Rng:NextNumber() < K.Chance then
				BrokerService.Arrive(broker)
			end
		end
	end
end

function BrokerService.Start(hooks: Hooks): Broker
	local broker: Broker = {
		Hooks = hooks,
		Model = nil,
		Offers = {},
		LeaveAt = 0,
		Running = true,
		Rng = Random.new(),
	}
	hooks.Set("BrokerOffers", "")
	task.spawn(run, broker)
	return broker
end

function BrokerService.Buy(broker: Broker, index: any, buyer: Player): (boolean, string?)
	local model = broker.Model
	local offer = broker.Offers[tonumber(index) or 0]
	if not model or not offer then
		return false, "He isn't selling that"
	end
	local character = buyer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root or (root.Position - model:GetPivot().Position).Magnitude > K.Reach + 8 then
		return false, "Stand closer. He doesn't raise his voice."
	end
	if offer.Left <= 0 then
		return false, "That was the last one"
	end
	if broker.Hooks.GetCash() < offer.Price then
		return false, `Need {Format.Money(offer.Price)}`
	end
	if not broker.Hooks.Deliver(offer.Id) then
		return false, "Your delivery pallet is full"
	end
	broker.Hooks.TakeCash(offer.Price)
	offer.Left -= 1
	local part = Config.GetPart(offer.Id) :: Config.Part
	local soldOut = true
	for _, other in broker.Offers do
		if other.Left > 0 then
			soldOut = false
		end
	end
	if soldOut then
		leave(broker, nil)
		broker.Hooks.Notify("The case is empty. So is the place he was standing.", "good")
	else
		publish(broker)
	end
	return true, `{part.Name} is on your pallet. You saved {Format.Money(offer.Full - offer.Price)}.`
end

function BrokerService.Stop(broker: Broker)
	broker.Running = false
	if broker.Model then
		broker.Model:Destroy()
		broker.Model = nil
	end
end

return BrokerService
