--!strict
-- Special waves change the weather. While the player's "Wave" attribute names
-- one, the white void takes on its light, fog and falling particles, a title
-- card announces it, and a tag under the threat panel lists what it does.
-- Everything here is local to this client and is put back when the raid ends.

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config")) :: any
local Sfx = require(script.Parent:WaitForChild("Sfx")) :: any

-- What each wave sounds like when it's announced: { sound, pitch }
local STING: { [string]: { any } } = {
	BloodMoon = { "WaveBlood", 1 },
	Blackout = { "WaveBlackout", 1 },
	GoldRush = { "WaveGold", 1 },
	Swarm = { "WaveSwarm", 1 },
	Titans = { "WaveTitan", 1 },
	Undermined = { "Burrow", 0.55 },
	Glitch = { "WaveGlitch", 1 },
	AirRaid = { "Alarm", 0.8 },
}

local player = Players.LocalPlayer

type Look = {
	Ambient: Color3,
	Fog: Color3,
	FogStart: number,
	FogEnd: number,
	Tint: Color3,
	Brightness: number,
	Contrast: number,
	Saturation: number,
	Accent: Color3, -- title and tag colour
	Particle: Color3?,
	ParticleRate: number?,
	ParticleSize: number?,
	ParticleFall: number?, -- studs/s downward (negative rises)
	ParticleGlow: number?, -- LightEmission
	Torch: boolean?, -- you carry a light
	Shake: number?, -- camera thump strength
	Flicker: boolean?, -- the picture drops out now and then
}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local LOOKS: { [string]: Look } = {
	BloodMoon = {
		Ambient = rgb(255, 120, 120), Fog = rgb(90, 6, 14), FogStart = 30, FogEnd = 190, Tint = rgb(255, 170, 170),
		Brightness = -0.05, Contrast = 0.25, Saturation = 0.2, Accent = rgb(255, 60, 60),
		Particle = rgb(255, 90, 40), ParticleRate = 30, ParticleSize = 0.35, ParticleFall = -3, ParticleGlow = 1,
	},
	Blackout = {
		Ambient = rgb(34, 38, 52), Fog = rgb(4, 5, 8), FogStart = 10, FogEnd = 95, Tint = rgb(190, 205, 255),
		Brightness = -0.12, Contrast = 0.2, Saturation = -0.4, Accent = rgb(150, 170, 255),
		Torch = true,
	},
	GoldRush = {
		Ambient = rgb(255, 236, 170), Fog = rgb(255, 214, 110), FogStart = 50, FogEnd = 220, Tint = rgb(255, 240, 190),
		Brightness = 0.03, Contrast = 0.1, Saturation = 0.35, Accent = rgb(255, 200, 40),
		Particle = rgb(255, 215, 80), ParticleRate = 45, ParticleSize = 0.3, ParticleFall = 5, ParticleGlow = 1,
	},
	Swarm = {
		Ambient = rgb(200, 255, 170), Fog = rgb(120, 170, 70), FogStart = 30, FogEnd = 170, Tint = rgb(215, 255, 190),
		Brightness = -0.03, Contrast = 0.12, Saturation = 0.1, Accent = rgb(150, 230, 70),
		Particle = rgb(60, 90, 30), ParticleRate = 60, ParticleSize = 0.18, ParticleFall = 1, ParticleGlow = 0,
	},
	Titans = {
		Ambient = rgb(210, 215, 225), Fog = rgb(120, 126, 138), FogStart = 30, FogEnd = 200, Tint = rgb(225, 228, 240),
		Brightness = -0.06, Contrast = 0.3, Saturation = -0.55, Accent = rgb(225, 228, 240),
		Particle = rgb(150, 150, 155), ParticleRate = 14, ParticleSize = 0.5, ParticleFall = 9, ParticleGlow = 0,
		Shake = 0.5,
	},
	Undermined = {
		Ambient = rgb(240, 215, 180), Fog = rgb(120, 92, 62), FogStart = 20, FogEnd = 140, Tint = rgb(255, 232, 200),
		Brightness = -0.04, Contrast = 0.15, Saturation = -0.2, Accent = rgb(230, 170, 100),
		Particle = rgb(120, 96, 70), ParticleRate = 50, ParticleSize = 0.6, ParticleFall = 0.6, ParticleGlow = 0,
		Shake = 0.15,
	},
	Glitch = {
		Ambient = rgb(150, 255, 190), Fog = rgb(4, 30, 14), FogStart = 30, FogEnd = 170, Tint = rgb(190, 255, 210),
		Brightness = -0.05, Contrast = 0.3, Saturation = -0.1, Accent = rgb(60, 255, 130),
		Particle = rgb(60, 255, 130), ParticleRate = 70, ParticleSize = 0.22, ParticleFall = 26, ParticleGlow = 1,
		Flicker = true,
	},
	AirRaid = {
		Ambient = rgb(170, 190, 225), Fog = rgb(38, 48, 70), FogStart = 40, FogEnd = 230, Tint = rgb(205, 220, 255),
		Brightness = -0.08, Contrast = 0.22, Saturation = -0.25, Accent = rgb(255, 200, 60),
		Particle = rgb(70, 70, 76), ParticleRate = 22, ParticleSize = 0.3, ParticleFall = 3, ParticleGlow = 0,
	},
}

-- What the void looks like when nothing is going on (read once, before we touch it)
local rest = {
	Ambient = Lighting.Ambient,
	OutdoorAmbient = Lighting.OutdoorAmbient,
	FogColor = Lighting.FogColor,
	FogStart = Lighting.FogStart,
	FogEnd = Lighting.FogEnd,
}

local grade = Instance.new("ColorCorrectionEffect")
grade.Name = "WaveGrade"
grade.Parent = Lighting

-- A wide, unseen slab that rides above the camera and sheds particles
local sky = Instance.new("Part")
sky.Name = "WaveSky"
sky.Anchored = true
sky.CanCollide = false
sky.CanQuery = false
sky.CanTouch = false
sky.Transparency = 1
sky.Size = Vector3.new(110, 1, 110)
local emitter = Instance.new("ParticleEmitter")
emitter.Enabled = false
emitter.EmissionDirection = Enum.NormalId.Bottom
emitter.Lifetime = NumberRange.new(3, 5)
emitter.SpreadAngle = Vector2.new(8, 8)
emitter.Rotation = NumberRange.new(0, 360)
emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.15, 0.1), NumberSequenceKeypoint.new(0.85, 0.2), NumberSequenceKeypoint.new(1, 1) })
emitter.Parent = sky
sky.Parent = Workspace

local torch = Instance.new("PointLight")
torch.Name = "WaveTorch"
torch.Range = 34
torch.Brightness = 2.2
torch.Color = rgb(235, 240, 255)
torch.Enabled = false

-- ── Title card and tag ───────────────────────────────────────────────────

local gui = Instance.new("ScreenGui")
gui.Name = "WaveFx"
gui.ResetOnSpawn = false
gui.DisplayOrder = 5
gui.Parent = player:WaitForChild("PlayerGui")

local function text(props: { [string]: any }): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.TextStrokeTransparency = 0.35
	for key, value in props do
		(label :: any)[key] = value
	end
	label.Parent = gui
	return label
end

local title = text({
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.42),
	Size = UDim2.fromOffset(900, 70),
	Font = Enum.Font.GothamBlack,
	TextSize = 58,
	TextTransparency = 1,
	Text = "",
})
local subtitle = text({
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.new(0.5, 0, 0.42, 50),
	Size = UDim2.fromOffset(900, 30),
	Font = Enum.Font.GothamBold,
	TextSize = 20,
	TextColor3 = Color3.new(1, 1, 1),
	TextTransparency = 1,
	Text = "",
})
local tag = text({
	Position = UDim2.fromOffset(10, 136),
	Size = UDim2.fromOffset(0, 26),
	AutomaticSize = Enum.AutomaticSize.X,
	BackgroundColor3 = rgb(20, 22, 28),
	BackgroundTransparency = 0.15,
	Font = Enum.Font.GothamBold,
	TextSize = 13,
	TextXAlignment = Enum.TextXAlignment.Left,
	Visible = false,
	Text = "",
})
do
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = tag
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 10)
	pad.PaddingRight = UDim.new(0, 10)
	pad.Parent = tag
end

-- "+60% health, x2 bounty", from the wave's numbers
local function summary(wave: any): string
	local bits = {}
	local function pct(label: string, value: number?)
		if value and value ~= 1 then
			local change = math.floor((value - 1) * 100 + 0.5)
			table.insert(bits, `{if change > 0 then "+" else ""}{change}% {label}`)
		end
	end
	pct("health", wave.Health)
	pct("speed", wave.Speed)
	if wave.Budget and wave.Budget ~= 1 then
		table.insert(bits, if wave.Budget > 1 then `x{wave.Budget} gnomes` else "far fewer gnomes")
	end
	if wave.Scale and wave.Scale ~= 1 then
		table.insert(bits, if wave.Scale > 1 then "giant" else "tiny")
	end
	if wave.AllBurrow then
		table.insert(bits, "all burrow")
	end
	if wave.AirShare and wave.AirShare >= 1 then
		table.insert(bits, "everything flies")
	end
	if wave.Blink then
		table.insert(bits, "they teleport")
	end
	if wave.Lifetime and wave.Lifetime < 1 then
		table.insert(bits, "they leave early")
	end
	pct("turret fire rate", wave.TurretRate)
	pct("turret range", wave.TurretRange)
	if wave.Bounty and wave.Bounty ~= 1 then
		table.insert(bits, `x{wave.Bounty} bounty`)
	end
	return table.concat(bits, "  ·  ")
end

local function splash(wave: any, look: Look)
	title.Text = wave.Name
	title.TextColor3 = look.Accent
	subtitle.Text = wave.Line
	local fadeIn = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local fadeOut = TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	title.TextSize = 90
	TweenService:Create(title, fadeIn, { TextTransparency = 0, TextStrokeTransparency = 0.35, TextSize = 58 }):Play()
	TweenService:Create(subtitle, fadeIn, { TextTransparency = 0, TextStrokeTransparency = 0.35 }):Play()
	task.delay(3.6, function()
		if title.Text == wave.Name then
			TweenService:Create(title, fadeOut, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
			TweenService:Create(subtitle, fadeOut, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
	end)
end

-- ── Applying a wave ──────────────────────────────────────────────────────

local current: Look? = nil

local function apply()
	local id = player:GetAttribute("Wave")
	local wave = Config.GetWave(id)
	local look: Look? = if wave then LOOKS[wave.Id] else nil
	current = look
	local slow = TweenInfo.new(2.2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	if wave and look then
		TweenService:Create(Lighting, slow, { Ambient = look.Ambient, OutdoorAmbient = look.Ambient, FogColor = look.Fog, FogStart = look.FogStart, FogEnd = look.FogEnd }):Play()
		TweenService:Create(grade, slow, { TintColor = look.Tint, Brightness = look.Brightness, Contrast = look.Contrast, Saturation = look.Saturation }):Play()
		if look.Particle then
			local fall = look.ParticleFall or 4
			emitter.Color = ColorSequence.new(look.Particle)
			emitter.Rate = look.ParticleRate or 30
			emitter.Size = NumberSequence.new(look.ParticleSize or 0.3)
			emitter.LightEmission = look.ParticleGlow or 0
			emitter.Speed = NumberRange.new(math.abs(fall) * 0.6, math.abs(fall) * 1.2)
			emitter.EmissionDirection = if fall < 0 then Enum.NormalId.Top else Enum.NormalId.Bottom
			emitter.Lifetime = NumberRange.new(2, math.clamp(30 / math.max(math.abs(fall), 1), 3, 8))
			emitter.Enabled = true
		else
			emitter.Enabled = false
		end
		torch.Enabled = look.Torch == true
		tag.Text = `{wave.Name}   {summary(wave)}`
		tag.TextColor3 = look.Accent
		tag.Visible = true
		splash(wave, look)
		local sting = STING[wave.Id]
		if sting then
			Sfx.Play(sting[1], sting[2])
		end
	else
		TweenService:Create(Lighting, slow, rest):Play()
		TweenService:Create(grade, slow, { TintColor = Color3.new(1, 1, 1), Brightness = 0, Contrast = 0, Saturation = 0 }):Play()
		emitter.Enabled = false
		torch.Enabled = false
		tag.Visible = false
	end
end

player:GetAttributeChangedSignal("Wave"):Connect(apply)
apply()

local rng = Random.new()
local nextThump = 0
local thump = 0
local nextFlicker = 0
RunService.RenderStepped:Connect(function(dt)
	local camera = Workspace.CurrentCamera
	local look = current
	if not camera then
		return
	end
	if look and look.Particle then
		local at = camera.CFrame.Position
		-- Rising particles start at the floor, falling ones well overhead
		local rising = (look.ParticleFall or 4) < 0
		sky.CFrame = CFrame.new(at.X, if rising then 1 else at.Y + 28, at.Z)
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if torch.Parent ~= root then
		torch.Parent = root
	end
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		-- Titans and tunnelling: the floor thumps under you
		local now = os.clock()
		if look and look.Shake then
			if now >= nextThump then
				nextThump = now + rng:NextNumber(0.9, 1.6)
				thump = look.Shake
			end
		end
		thump = math.max(thump - dt * 1.6, 0)
		humanoid.CameraOffset = if thump > 0 then Vector3.new(rng:NextNumber(-1, 1), rng:NextNumber(-1, 1), 0) * thump * 0.35 else Vector3.zero
	end
	if look and look.Flicker then
		local now = os.clock()
		if now >= nextFlicker then
			nextFlicker = now + rng:NextNumber(1.5, 5)
			grade.Saturation = -1
			grade.Brightness = rng:NextNumber(-0.3, 0.2)
			task.delay(rng:NextNumber(0.05, 0.14), function()
				if current == look then
					grade.Saturation = look.Saturation
					grade.Brightness = look.Brightness
				end
			end)
		end
	end
end)
