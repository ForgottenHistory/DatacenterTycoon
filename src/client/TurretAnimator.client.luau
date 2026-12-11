--!strict
-- Turret visuals: heads swing smoothly toward their target (AimAt attribute),
-- kick back when they fire, flamers spew fire while Firing is set, and the
-- server's batched TurretShots become tracers, shells and lightning.

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any
local Fx = require(script.Parent:WaitForChild("Fx")) :: any
local Sfx = require(script.Parent:WaitForChild("Sfx")) :: any
local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Effects") :: RemoteEvent

local TURN_SPEED = { Sentry = 9, Flamer = 6, AntiTank = 2.2, Tesla = 0, Thumper = 0, Orbital = 1.6 }
local RECOIL = { Sentry = 0.25, Flamer = 0, AntiTank = 1.1, Tesla = 0, Thumper = 0, Orbital = 0 }

type TurretAnim = {
	Model: Model,
	Kind: string,
	Head: Model?,
	Base: CFrame?, -- the head's rest pivot as the server built it
	Yaw: number,
	Droop: number,
	Recoil: number,
	NextFlame: number,
	Spins: { { Model: Model, Offset: CFrame, Rate: number } }?, -- parts that turn by themselves
	SpinTime: number,
}

local turrets: { [Model]: TurretAnim } = {}
local rng = Random.new()

local function track(model: Instance)
	if not model:IsA("Model") or turrets[model] then
		return
	end
	local head = model:WaitForChild("Head", 5) :: Model?
	turrets[model] = {
		Model = model,
		Kind = (model:GetAttribute("TurretBase") :: string?) or (model:GetAttribute("TurretType") :: string?) or "Sentry",
		Head = head,
		Base = nil, -- read once the head's pivot part has arrived
		Yaw = 0,
		Droop = 0,
		Recoil = 0,
		NextFlame = 0,
		Spins = nil,
		SpinTime = 0,
	}
end

CollectionService:GetInstanceAddedSignal("Turret"):Connect(function(m)
	task.spawn(track, m)
end)
CollectionService:GetInstanceRemovedSignal("Turret"):Connect(function(m)
	turrets[m :: Model] = nil
end)
for _, m in CollectionService:GetTagged("Turret") do
	task.spawn(track, m)
end

local function muzzleOf(t: TurretAnim): Vector3?
	local head = t.Head
	local pivot = head and head.PrimaryPart
	local muzzle = pivot and pivot:FindFirstChild("Muzzle") :: Attachment?
	return if muzzle then muzzle.WorldPosition else nil
end

local function flame(from: Vector3, dir: Vector3, range: number)
	for _ = 1, 2 do
		local spread = CFrame.Angles(rng:NextNumber(-0.25, 0.25), rng:NextNumber(-0.3, 0.3), 0)
		local d = (CFrame.lookAt(Vector3.zero, dir) * spread).LookVector
		local p = Instance.new("Part")
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Material = Enum.Material.Neon
		p.Shape = Enum.PartType.Ball
		p.Color = Color3.fromRGB(255, rng:NextInteger(120, 200), 40)
		p.Size = Vector3.one * 0.6
		p.CFrame = CFrame.new(from)
		p.Parent = Fx.Folder()
		local time = rng:NextNumber(0.35, 0.5)
		TweenService:Create(p, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = from + d * range * rng:NextNumber(0.8, 1.05) + Vector3.new(0, 1, 0),
			Size = Vector3.one * rng:NextNumber(2.5, 3.6),
			Transparency = 1,
			Color = Color3.fromRGB(120, 40, 20),
		}):Play()
		Debris:AddItem(p, time + 0.05)
	end
end

local function lightning(points: { Vector3 })
	local color = Color3.fromRGB(150, 235, 255)
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local last = a
		local segments = 5
		for s = 1, segments do
			local nextPoint = if s == segments
				then b
				else a:Lerp(b, s / segments) + rng:NextUnitVector() * math.min((b - a).Magnitude * 0.08, 1.5)
			Fx.Tracer(last, nextPoint, color, 0.18)
			last = nextPoint
		end
	end
end

-- Later turrets share a body with an early one but not its voice: { sound, pitch }
local VOICE: { [string]: { any } } = {
	PlasmaSentry = { "Plasma", 1.15 },
	Flak = { "Flak", 1.4 },
	Sam = { "Rocket", 1 },
	Starfall = { "Chrono", 0.8 },
	Chrono = { "Chrono", 0.9 },
	Rail = { "Rail", 1.1 },
	Mortar = { "Mortar", 1 },
	LongTom = { "Cannon", 0.7 },
	Storm = { "Thunder", 1 },
}

remote.OnClientEvent:Connect(function(kind: string, shots: any)
	if kind ~= "TurretShots" then
		return
	end
	for _, shot in shots do
		local model, turretKind, points = shot[1], shot[2], shot[3]
		local t = turrets[model]
		if t then
			t.Recoil = 1
		end
		local from = if t then muzzleOf(t) else nil
		if not from then
			continue
		end
		local tint = Color3.fromRGB(255, 200, 60)
		local tt = Config.GetTurret(model:GetAttribute("TurretType"))
		if tt then
			tint = tt.Color
		end
		local real = model:GetAttribute("TurretType")
		local voice = VOICE[real]
		if turretKind == "Cryo" then
			Fx.Ring(points[1], points[2].X, tint, 0.7)
			Fx.Ring(points[1], points[2].X * 0.5, Color3.new(1, 1, 1), 0.5)
		elseif turretKind == "Thumper" then
			Fx.Ring(points[1], points[2].X, tint, 0.45)
			Fx.Ring(points[1], points[2].X * 0.6, Color3.fromRGB(90, 86, 80), 0.6)
			Sfx.PlayAt("Thump", points[1], if real == "Quake" then 0.7 else 1)
		elseif turretKind == "Orbital" then
			Fx.Tracer(from, from + Vector3.new(0, 400, 0), tint, 0.35)
			Fx.Strike(points[1], points[2].X, tint)
			Sfx.PlayAt("Orbital", points[1], if real == "Judgement" then 0.8 else 1)
		elseif turretKind == "Tesla" then
			points[1] = from
			lightning(points)
			Sfx.PlayAt(if voice then voice[1] else "Tesla", from, if voice then voice[2] else 1)
		elseif turretKind == "AntiTank" then
			Fx.Tracer(from, points[1], Color3.fromRGB(255, 170, 60), 0.4)
			Fx.Boom(from, 2, Color3.fromRGB(255, 220, 140))
			Fx.Boom(points[1], 6)
			Sfx.PlayAt(if voice then voice[1] else "Cannon", from, if voice then voice[2] else 1)
			Sfx.PlayAt("Explosion", points[1])
		else
			Fx.Tracer(from, points[1], Color3.fromRGB(255, 220, 90), 0.1)
			Sfx.PlayAt(if voice then voice[1] else "Sentry", from, (if voice then voice[2] else 1) * (0.95 + math.random() * 0.1))
		end
	end
end)

local wasPowered: { [Model]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local wasFiring: { [Model]: boolean } = setmetatable({}, { __mode = "k" }) :: any

RunService.RenderStepped:Connect(function(dt)
	local camera = Workspace.CurrentCamera
	local camPos = if camera then camera.CFrame.Position else Vector3.zero
	local now = os.clock()
	for model, t in turrets do
		if not model.Parent then
			turrets[model] = nil
			Sfx.SetLoop(model, "Flame", false)
			continue
		end
		local head = t.Head
		if head and not t.Base and head.PrimaryPart then
			t.Base = head:GetPivot()
		end
		local base = t.Base
		local disabled = model:GetAttribute("Disabled") == true
		-- a cable just went in: it wakes up
		local powered = model:GetAttribute("Powered") == true
		if powered and wasPowered[model] == false then
			Sfx.PlayAt("TurretOn", model:GetPivot().Position)
		end
		wasPowered[model] = powered
		-- the solar lance opens with a searing burst over its roar
		local firing = model:GetAttribute("Firing") == true and not disabled
		if firing and not wasFiring[model] and model:GetAttribute("TurretType") == "Solar" then
			Sfx.PlayAt("Beam", model:GetPivot().Position)
		end
		wasFiring[model] = firing
		if t.Kind == "Flamer" and base then
			Sfx.SetLoop(model, "Flame", model:GetAttribute("Firing") == true and not disabled, base.Position)
		end
		if not head or not base or (base.Position - camPos).Magnitude > 300 then
			continue
		end
		local turn = TURN_SPEED[t.Kind] or 5
		local aimAt = model:GetAttribute("AimAt") :: Vector3?
		if aimAt and turn > 0 and not disabled then
			local rel = base:PointToObjectSpace(aimAt)
			local want = math.atan2(-rel.X, -rel.Z)
			local diff = (want - t.Yaw + math.pi) % (math.pi * 2) - math.pi
			t.Yaw += math.clamp(diff, -turn * dt, turn * dt)
		end
		-- A knocked-out turret slumps forward
		local droopTarget = if disabled and t.Kind ~= "Tesla" and t.Kind ~= "Thumper" then -0.45 else 0
		t.Droop += (droopTarget - t.Droop) * math.min(dt * 4, 1)
		-- Halos, dials and rings keep turning while the turret works
		if not t.Spins then
			local spins = {}
			for _, child in head:GetChildren() do
				if child.Name == "Spin" and child:IsA("Model") and child.PrimaryPart then
					table.insert(spins, { Model = child, Offset = base:ToObjectSpace(child:GetPivot()), Rate = (child:GetAttribute("Rate") :: number?) or 1 })
				end
			end
			t.Spins = spins
		end
		if not disabled then
			t.SpinTime += dt
		end
		local function spin()
			local at = head:GetPivot()
			for _, s in t.Spins :: any do
				s.Model:PivotTo(at * s.Offset * CFrame.Angles(0, t.SpinTime * s.Rate, 0))
			end
		end
		if t.Kind == "Thumper" then
			-- The weight drops on the shot and is winched back up; unpowered, it rests on the floor
			t.Recoil = math.max(t.Recoil - dt * 0.9, 0)
			local drop = if disabled then 1 else t.Recoil ^ 3
			head:PivotTo(base * CFrame.new(0, -1.75 * drop, 0))
			spin()
			continue
		end
		t.Recoil = math.max(t.Recoil - dt * 5, 0)
		head:PivotTo(base * CFrame.Angles(0, t.Yaw, 0) * CFrame.Angles(t.Droop, 0, 0) * CFrame.new(0, 0, t.Recoil * (RECOIL[t.Kind] or 0)))
		spin()

		if t.Kind == "Flamer" and model:GetAttribute("Firing") == true and not disabled and now >= t.NextFlame then
			t.NextFlame = now + 0.035
			local from = muzzleOf(t)
			if from then
				local look = (base * CFrame.Angles(0, t.Yaw, 0)).LookVector
				flame(from, look, 24)
			end
		end
	end
end)
