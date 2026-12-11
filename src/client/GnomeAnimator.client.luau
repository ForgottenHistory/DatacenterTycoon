--!strict
-- Procedural animation for gnome rigs (see tools/BuildGnomeRigs.luau). Poses
-- the Motor6D joints every frame from how fast each gnome moves plus the
-- state flags the server sets on the model:
--   Action = "" | "Steal" | "Carry" | "Aim"
--   ShotAt  = changes on every shot (recoil)
--   AimAt   = Vector3 the tank's turret tracks
-- Things that fly have no rig: their propellers and rotors are joints named
-- Spin (Axis, Rate attributes) and a dragon's wings are joints named Flap
-- (Side, Amp, Rate), and those are all this script moves on them.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local CULL_DISTANCE = 260
local FLYERS = { Copter = true, Balloon = true, Plane = true, Airship = true, Carrier = true, Dragon = true }
local Sfx = require(script.Parent:WaitForChild("Sfx")) :: any
local SMOOTH = 14

type Anim = {
	Model: Model,
	Kind: string,
	Root: BasePart?,
	Joints: { [string]: Motor6D },
	Moving: { Motor6D }?, -- flyers: every Spin and Flap joint
	Breath: ParticleEmitter?,
	Pose: { [string]: CFrame },
	Phase: number,
	Move: number,
	Recoil: number,
	Yaw: number,
	Seed: number,
}

local anims: { [Model]: Anim } = {}
local rng = Random.new()

local function refreshJoints(a: Anim)
	local moving = if FLYERS[a.Kind] then {} else nil
	for _, d in a.Model:GetDescendants() do
		if d:IsA("Motor6D") then
			a.Joints[d.Name] = d
			if moving then
				table.insert(moving, d)
			end
		elseif d:IsA("ParticleEmitter") and d.Name == "Breath" then
			a.Breath = d
		end
	end
	a.Moving = moving
	a.Root = a.Model.PrimaryPart or a.Model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function track(model: Instance)
	if not model:IsA("Model") or anims[model] then
		return
	end
	local a: Anim = {
		Model = model,
		Kind = (model:GetAttribute("Gnome") :: string?) or "Thief",
		Root = nil,
		Joints = {},
		Pose = {},
		Phase = rng:NextNumber(0, math.pi * 2),
		Move = 0,
		Recoil = 0,
		Yaw = 0,
		Seed = rng:NextNumber(0, 100),
	}
	anims[model] = a
	refreshJoints(a)
	-- Parts can stream in after the model itself
	model.DescendantAdded:Connect(function(d)
		if d:IsA("Motor6D") or d:IsA("BasePart") then
			refreshJoints(a)
		end
	end)
	model:GetAttributeChangedSignal("ShotAt"):Connect(function()
		a.Recoil = 1
	end)
end

CollectionService:GetInstanceAddedSignal("Gnome"):Connect(track)
CollectionService:GetInstanceRemovedSignal("Gnome"):Connect(function(model)
	anims[model :: Model] = nil
	Sfx.SetLoop(model, "Flame", false)
end)
for _, model in CollectionService:GetTagged("Gnome") do
	track(model)
end

local function set(a: Anim, name: string, target: CFrame, alpha: number)
	local joint = a.Joints[name]
	if not joint then
		return
	end
	local current = a.Pose[name] or CFrame.identity
	current = current:Lerp(target, alpha)
	a.Pose[name] = current
	joint.Transform = current
end

local function rx(x: number): CFrame
	return CFrame.Angles(x, 0, 0)
end

-- Positive X rotation swings a hanging limb forward; negative leans a torso forward.
local function animateGnome(a: Anim, dt: number, speed: number, t: number)
	local action = (a.Model:GetAttribute("Action") :: string?) or ""
	local brute = a.Kind == "Brute"
	local target = math.clamp(speed / 7, 0, 1)
	a.Move += (target - a.Move) * math.min(dt * 8, 1)
	local m = a.Move
	a.Phase += dt * (3 + speed * (if brute then 0.45 else 0.7))
	local sw = math.sin(a.Phase)
	local alpha = math.min(dt * SMOOTH, 1)
	local breathe = math.sin(t * 2.2 + a.Seed) * 0.03

	-- Legs: a stubby waddle
	local stride = (if brute then 0.55 else 0.75) * m
	if a.Model:GetAttribute("Skate") == true then
		-- Front foot planted on the deck, back foot kicking
		set(a, "LeftHip", rx(0.2 * m), alpha)
		set(a, "RightHip", rx(-math.max(math.sin(a.Phase * 0.5), 0) * 1.1 * m), alpha)
	else
		set(a, "LeftHip", rx(sw * stride), alpha)
		set(a, "RightHip", rx(-sw * stride), alpha)
	end

	-- Body: bob, side-to-side waddle, lean into the run
	local bob = math.abs(math.cos(a.Phase)) * (if brute then 0.28 else 0.18) * m + breathe
	local lean = -0.12 * m
	local roll = sw * (if brute then 0.12 else 0.09) * m
	local headTilt = 0
	local armL = -sw * 0.65 * m
	local armR = sw * 0.65 * m
	local armLIn, armRIn = 0, 0

	if action == "Steal" then
		-- Both hands rummaging in the rack
		local grab = math.sin(t * 14 + a.Seed)
		armL = 1.35 + grab * 0.25
		armR = 1.35 - grab * 0.25
		armLIn, armRIn = 0.25, -0.25
		lean = -0.3
		headTilt = -0.2
		bob = math.abs(grab) * 0.05
	elseif action == "Carry" then
		-- Hunched, arms back, legging it
		armL = -0.5 + armL * 0.4
		armR = -0.5 + armR * 0.4
		lean = -0.35
		headTilt = 0.15
	elseif action == "Aim" then
		-- Rifle up, off hand on the stock
		armR = 0.35 + a.Recoil * 0.4
		armL = 0.95
		armLIn = 0.55
		lean = -0.05 + a.Recoil * 0.08
		headTilt = -0.05
	elseif brute then
		-- Mace arm swings wide
		armR = sw * 1.0 * m + 0.15
		armRIn = -0.15
	end

	set(a, "Root", CFrame.new(0, bob, 0) * CFrame.Angles(lean, 0, roll), alpha)
	set(a, "Neck", CFrame.Angles(headTilt + breathe, math.sin(t * 0.7 + a.Seed) * 0.15 * (1 - m), -roll * 0.6), alpha)
	set(a, "LeftShoulder", CFrame.Angles(armL, 0, armLIn - 0.08), alpha)
	set(a, "RightShoulder", CFrame.Angles(armR, 0, armRIn + 0.08), alpha)
end

-- Propellers turn, wings beat, and a dragon breathing fire roars
local function animateFlyer(a: Anim, t: number)
	for _, joint in a.Moving or {} do
		if joint.Name == "Spin" then
			local axis = joint:GetAttribute("Axis") :: Vector3?
			local rate = joint:GetAttribute("Rate") :: number?
			joint.Transform = CFrame.fromAxisAngle(axis or Vector3.yAxis, t * (rate or 30))
		elseif joint.Name == "Flap" then
			local side = (joint:GetAttribute("Side") :: number?) or 1
			local beat = math.sin(t * ((joint:GetAttribute("Rate") :: number?) or 6) + a.Seed)
			joint.Transform = CFrame.Angles(0, 0, side * (beat * ((joint:GetAttribute("Amp") :: number?) or 0.5) + 0.12))
		end
	end
	local breath = a.Breath
	if breath then
		Sfx.SetLoop(a.Model, "Flame", breath.Enabled, (a.Root :: BasePart).Position)
	end
end

local function animateTank(a: Anim, dt: number, speed: number, t: number)
	local root = a.Root :: BasePart
	local alpha = math.min(dt * SMOOTH, 1)
	local target = math.clamp(speed / 5, 0, 1)
	a.Move += (target - a.Move) * math.min(dt * 5, 1)
	local m = a.Move

	-- Turret swings toward its target at a fixed traverse speed
	local aimAt = a.Model:GetAttribute("AimAt") :: Vector3?
	local want = 0
	if aimAt then
		local rel = root.CFrame:PointToObjectSpace(aimAt)
		want = math.atan2(-rel.X, -rel.Z)
	end
	local diff = (want - a.Yaw + math.pi) % (math.pi * 2) - math.pi
	local step = 1.6 * dt
	a.Yaw += math.clamp(diff, -step, step)
	if a.Joints.Turret then
		a.Joints.Turret.Transform = CFrame.Angles(0, a.Yaw, 0)
	end

	-- Barrel slams back on firing; hull rocks and rumbles
	set(a, "Barrel", CFrame.new(0, 0, a.Recoil * 1.2) * rx(0.04), math.min(dt * 30, 1))
	local rumble = math.sin(t * 31 + a.Seed) * 0.035 * m
	set(a, "Hull", CFrame.new(0, rumble, 0) * rx(a.Recoil * 0.07 + math.sin(t * 9) * 0.008 * m), alpha)
end

RunService.PreSimulation:Connect(function(dt)
	local camera = Workspace.CurrentCamera
	local camPos = if camera then camera.CFrame.Position else Vector3.zero
	local t = os.clock()
	for model, a in anims do
		if not model.Parent then
			anims[model] = nil
			Sfx.SetLoop(model, "Flame", false)
			continue
		end
		local root = a.Root
		if not root or not root.Parent then
			refreshJoints(a)
			continue
		end
		if (root.Position - camPos).Magnitude > CULL_DISTANCE then
			continue
		end
		local v = root.AssemblyLinearVelocity
		local speed = Vector3.new(v.X, 0, v.Z).Magnitude
		a.Recoil = math.max(a.Recoil - dt * 6, 0)
		if a.Moving then
			animateFlyer(a, t)
		elseif a.Kind == "Tank" then
			animateTank(a, dt, speed, t)
		else
			animateGnome(a, dt, speed, t)
		end
	end
end)
