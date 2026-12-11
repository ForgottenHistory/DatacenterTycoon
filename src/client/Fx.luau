--!strict
-- Local-only visual effects: tracers, tank shells, gnome poofs.

local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Format = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Format")) :: any

local Fx = {}

local folder = Instance.new("Folder")
folder.Name = "Fx"
folder.Parent = Workspace

local function effectPart(size: Vector3, cf: CFrame, color: Color3, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Color = color
	p.Size = size
	p.CFrame = cf
	if shape then
		p.Shape = shape
	end
	p.Parent = folder
	return p
end

local function fade(p: BasePart, time: number, props: { [string]: any }?)
	local goal: { [string]: any } = props or {}
	goal.Transparency = 1
	TweenService:Create(p, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goal):Play()
	Debris:AddItem(p, time + 0.05)
end

function Fx.Folder(): Folder
	return folder
end

function Fx.Tracer(from: Vector3, to: Vector3, color: Color3, thick: number?)
	local dist = (to - from).Magnitude
	if dist < 0.1 then
		return
	end
	local w = thick or 0.12
	local p = effectPart(Vector3.new(w, w, dist), CFrame.lookAt(from, to) * CFrame.new(0, 0, -dist / 2), color)
	fade(p, 0.12)
	-- Muzzle flash and impact spark
	local flash = effectPart(Vector3.one * (w * 4), CFrame.new(from), Color3.fromRGB(255, 240, 180), Enum.PartType.Ball)
	fade(flash, 0.06)
	local spark = effectPart(Vector3.one * (w * 5), CFrame.new(to), color, Enum.PartType.Ball)
	fade(spark, 0.15, { Size = Vector3.one * w * 10 })
end

function Fx.Boom(at: Vector3, radius: number, color: Color3?)
	local ball = effectPart(Vector3.one * 1, CFrame.new(at), color or Color3.fromRGB(255, 150, 40), Enum.PartType.Ball)
	ball.Transparency = 0.2
	fade(ball, 0.45, { Size = Vector3.one * radius * 2 })
	local ring = effectPart(Vector3.new(0.2, 1, 1), CFrame.new(at.X, 1.05, at.Z) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(60, 60, 60), Enum.PartType.Cylinder)
	ring.Material = Enum.Material.SmoothPlastic
	ring.Transparency = 0.3
	fade(ring, 1.2, { Size = Vector3.new(0.2, radius * 2.4, radius * 2.4) })
end

-- Telegraphed artillery: a red target ring, then a lobbed shell
function Fx.Shell(from: Vector3, to: Vector3, flight: number, splash: number)
	local marker = effectPart(Vector3.new(0.15, splash * 2, splash * 2), CFrame.new(to.X, 1.08, to.Z) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(255, 40, 40), Enum.PartType.Cylinder)
	marker.Transparency = 0.55
	TweenService:Create(marker, TweenInfo.new(flight / 4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Transparency = 0.2 }):Play()

	local shell = effectPart(Vector3.one * 1.1, CFrame.new(from), Color3.fromRGB(40, 40, 40), Enum.PartType.Ball)
	shell.Material = Enum.Material.SmoothPlastic
	Fx.Boom(from, 1.5, Color3.fromRGB(255, 220, 120))

	local peak = math.max((to - from).Magnitude * 0.35, 8)
	local start = os.clock()
	task.spawn(function()
		while true do
			local t = math.min((os.clock() - start) / flight, 1)
			local pos = from:Lerp(to, t) + Vector3.new(0, 4 * peak * t * (1 - t), 0)
			shell.CFrame = CFrame.new(pos)
			if t >= 1 then
				break
			end
			task.wait()
		end
		shell:Destroy()
		marker:Destroy()
		Fx.Boom(to, splash)
	end)
end

-- Dropped from the air: the same red ring, and a bomb that falls faster the lower it gets
function Fx.Bomb(from: Vector3, to: Vector3, flight: number, splash: number)
	local marker = effectPart(Vector3.new(0.15, splash * 2, splash * 2), CFrame.new(to.X, 1.08, to.Z) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(255, 40, 40), Enum.PartType.Cylinder)
	marker.Transparency = 0.55
	TweenService:Create(marker, TweenInfo.new(flight / 4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Transparency = 0.2 }):Play()
	local bomb = effectPart(Vector3.new(0.9, 0.9, 2), CFrame.new(from), Color3.fromRGB(35, 35, 38))
	bomb.Material = Enum.Material.Metal
	local fins = effectPart(Vector3.new(1.3, 0.12, 0.6), CFrame.new(from), Color3.fromRGB(255, 60, 40))
	local start = os.clock()
	task.spawn(function()
		local last = from
		while true do
			local t = math.min((os.clock() - start) / flight, 1)
			local level = from:Lerp(to, t)
			local pos = Vector3.new(level.X, from.Y + (to.Y - from.Y) * t * t, level.Z)
			local dir = pos - last
			if dir.Magnitude > 0.01 then
				bomb.CFrame = CFrame.lookAt(pos, pos + dir)
				fins.CFrame = bomb.CFrame * CFrame.new(0, 0, 1)
			end
			last = pos
			if t >= 1 then
				break
			end
			task.wait()
		end
		bomb:Destroy()
		fins:Destroy()
		marker:Destroy()
		Fx.Boom(to, splash)
	end)
end

local RUBBLE = Color3.fromRGB(70, 66, 62)

-- The floor cracking where something is about to come up
function Fx.Burrow(at: Vector3, time: number, scale: number)
	local rng = Random.new()
	local radius = 1.6 + 1.4 * scale
	local crack = effectPart(Vector3.new(0.1, 0.6, 0.6), CFrame.new(at.X, 1.06, at.Z) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(25, 22, 20), Enum.PartType.Cylinder)
	crack.Material = Enum.Material.SmoothPlastic
	TweenService:Create(crack, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = Vector3.new(0.1, radius * 2, radius * 2) }):Play()
	Debris:AddItem(crack, time + 4)
	task.delay(time, function()
		TweenService:Create(crack, TweenInfo.new(3.5), { Transparency = 1 }):Play()
	end)
	local warn = effectPart(Vector3.new(0.12, radius * 2.3, radius * 2.3), CFrame.new(at.X, 1.04, at.Z) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(255, 150, 40), Enum.PartType.Cylinder)
	warn.Transparency = 0.75
	TweenService:Create(warn, TweenInfo.new(time / 5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Transparency = 0.4 }):Play()
	Debris:AddItem(warn, time)
	task.spawn(function()
		local stop = os.clock() + time
		while os.clock() < stop do
			local a = rng:NextNumber(0, math.pi * 2)
			local r = rng:NextNumber(0, radius * 0.8)
			local from = Vector3.new(at.X + math.cos(a) * r, 1.1, at.Z + math.sin(a) * r)
			local size = rng:NextNumber(0.25, 0.6) * math.min(scale, 2.5)
			local p = effectPart(Vector3.one * size, CFrame.new(from) * CFrame.Angles(rng:NextNumber(0, 3), rng:NextNumber(0, 3), 0), RUBBLE)
			p.Material = Enum.Material.Concrete
			fade(p, 0.45, { Position = from + Vector3.new(0, rng:NextNumber(0.8, 2) * math.min(scale, 2.5), 0) })
			task.wait(0.07)
		end
	end)
end

-- ...and coming up
function Fx.Erupt(at: Vector3, scale: number)
	local rng = Random.new()
	local reach = 3 + 2.5 * scale
	for _ = 1, 16 do
		local size = rng:NextNumber(0.4, 1.1) * math.min(scale, 3)
		local from = Vector3.new(at.X, 1.2, at.Z)
		local p = effectPart(Vector3.new(size, size * 0.6, size), CFrame.new(from) * CFrame.Angles(rng:NextNumber(0, 3), rng:NextNumber(0, 3), 0), RUBBLE)
		p.Material = Enum.Material.Concrete
		local a = rng:NextNumber(0, math.pi * 2)
		local out = Vector3.new(math.cos(a), 0, math.sin(a)) * rng:NextNumber(0.4, 1) * reach
		fade(p, rng:NextNumber(0.6, 1), { Position = from + out + Vector3.new(0, rng:NextNumber(1, 3) * scale, 0), Orientation = Vector3.new(rng:NextNumber(-300, 300), rng:NextNumber(-300, 300), 0) })
	end
	Fx.Ring(at, reach * 1.3, Color3.fromRGB(120, 112, 104), 0.7)
end

-- A glitching gnome skipping from one place to another
function Fx.Blink(from: Vector3, to: Vector3)
	local color = Color3.fromRGB(60, 255, 130)
	Fx.Tracer(from, to, color, 0.3)
	for _, at in { from, to } do
		local ghost = effectPart(Vector3.new(1.6, 3, 1.6), CFrame.new(at), color)
		ghost.Material = Enum.Material.ForceField
		fade(ghost, 0.35, { Size = Vector3.new(0.2, 5, 0.2) })
	end
end

-- A flat shockwave spreading across the floor
function Fx.Ring(at: Vector3, radius: number, color: Color3, time: number?)
	for i = 0, 1 do
		local ring = effectPart(Vector3.new(0.14, 1, 1), CFrame.new(at.X, 1.07 + i * 0.02, at.Z) * CFrame.Angles(0, 0, math.rad(90)), color, Enum.PartType.Cylinder)
		ring.Transparency = 0.45 + i * 0.25
		fade(ring, (time or 0.5) * (1 + i * 0.5), { Size = Vector3.new(0.14, radius * 2, radius * 2) })
	end
end

-- A column of light from very far up
function Fx.Strike(at: Vector3, radius: number, color: Color3)
	local height = 500
	local floor = Vector3.new(at.X, 1, at.Z)
	local core = effectPart(Vector3.new(height, radius * 0.5, radius * 0.5), CFrame.new(floor + Vector3.new(0, height / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color3.new(1, 1, 1), Enum.PartType.Cylinder)
	fade(core, 0.7, { Size = Vector3.new(height, 0.1, 0.1) })
	local glow = effectPart(Vector3.new(height, radius * 1.3, radius * 1.3), CFrame.new(floor + Vector3.new(0, height / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)), color, Enum.PartType.Cylinder)
	glow.Transparency = 0.55
	fade(glow, 0.9, { Size = Vector3.new(height, radius * 0.2, radius * 0.2) })
	Fx.Boom(floor, radius * 1.4, color)
	Fx.Ring(floor, radius * 2.2, color, 0.6)
end

function Fx.Poof(at: Vector3, bounty: number, big: boolean)
	local rng = Random.new()
	local count = if big then 24 else 10
	for _ = 1, count do
		local size = if big then rng:NextNumber(0.8, 2) else rng:NextNumber(0.3, 0.7)
		local p = effectPart(Vector3.one * size, CFrame.new(at), Color3.fromRGB(255, 255, 255), Enum.PartType.Ball)
		p.Material = Enum.Material.SmoothPlastic
		local dir = rng:NextUnitVector() * (if big then 10 else 4)
		fade(p, 0.6, { Position = at + dir + Vector3.new(0, 2, 0), Size = Vector3.one * size * 2 })
	end
	if big then
		Fx.Boom(at, 12)
	end

	local anchor = effectPart(Vector3.one * 0.1, CFrame.new(at), Color3.new(), nil)
	anchor.Transparency = 1
	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.fromOffset(120, 32)
	billboard.AlwaysOnTop = true
	billboard.StudsOffset = Vector3.new(0, 2, 0)
	billboard.Adornee = anchor
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextColor3 = Color3.fromRGB(110, 255, 140)
	label.TextStrokeTransparency = 0.2
	label.Text = "+" .. Format.Money(bounty)
	label.Parent = billboard
	billboard.Parent = anchor
	TweenService:Create(billboard, TweenInfo.new(1.2), { StudsOffset = Vector3.new(0, 6, 0) }):Play()
	TweenService:Create(label, TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	Debris:AddItem(anchor, 1.3)
end

return Fx
