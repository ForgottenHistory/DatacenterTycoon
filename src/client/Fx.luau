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
