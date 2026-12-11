--!strict
-- The player's gun: builds the held Tool for each weapon tier and validates
-- shots. The client says what it aimed at (so hits feel instant despite
-- latency); the server checks rate, range and line of sight before dealing
-- damage.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage.Shared.Config)
local GnomeService = require(script.Parent.GnomeService)

local CombatService = {}

CombatService.ToolName = "Blaster"

local function weld(handle: BasePart, p: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = handle
	w.Part1 = p
	w.Parent = p
end

local function piece(tool: Tool, handle: BasePart, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Size = size
	p.Color = color
	p.Material = material or Enum.Material.Metal
	if shape then
		p.Shape = shape
	end
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.CFrame = handle.CFrame * offset
	weld(handle, p)
	p.Parent = tool
	return p
end

-- Barrel points along the handle's -Z
function CombatService.BuildTool(weapon: Config.Weapon): Tool
	local tool = Instance.new("Tool")
	tool.Name = CombatService.ToolName
	tool.ToolTip = weapon.Name
	tool.CanBeDropped = false
	tool.RequiresHandle = true
	tool:SetAttribute("Tier", weapon.Look)

	local look = weapon.Look
	local dark = Color3.fromRGB(35, 37, 42)
	local length = 1.4 + math.min(look, 6) * 0.35

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.35, 0.9, 0.5)
	handle.Color = dark
	handle.Material = Enum.Material.Metal
	handle.CanCollide = false
	handle.CanQuery = false
	handle.CanTouch = false
	handle.Massless = true
	handle.Parent = tool

	-- Body sits above and in front of the grip
	piece(tool, handle, Vector3.new(0.4, 0.45, length), CFrame.new(0, 0.55, -length / 2 + 0.3), dark)
	piece(tool, handle, Vector3.new(0.42, 0.1, length * 0.8), CFrame.new(0, 0.7, -length / 2 + 0.3), weapon.Color, Enum.Material.Neon)

	local barrelLength = 0.6 + math.min(look, 6) * 0.15
	local barrelZ = -length + 0.3 - barrelLength / 2
	if look == 4 then
		-- Minigun: a ring of barrels
		for i = 0, 5 do
			local a = i / 6 * math.pi * 2
			piece(tool, handle, Vector3.new(barrelLength + 0.6, 0.12, 0.12), CFrame.new(math.cos(a) * 0.15, 0.55 + math.sin(a) * 0.15, barrelZ - 0.3) * CFrame.Angles(0, math.rad(90), 0), Color3.fromRGB(80, 80, 85), nil, Enum.PartType.Cylinder)
		end
		barrelLength += 0.6
	elseif look >= 5 then
		piece(tool, handle, Vector3.new(barrelLength, 0.45, 0.45), CFrame.new(0, 0.55, barrelZ) * CFrame.Angles(0, math.rad(90), 0), weapon.Color, Enum.Material.Neon, Enum.PartType.Cylinder)
		-- Past plasma the guns stop looking like guns: coils down the body and a core at the muzzle
		for i = 1, look - 5 do
			piece(tool, handle, Vector3.new(0.1, 0.75, 0.75), CFrame.new(0, 0.55, -length * i / (look - 4) + 0.3) * CFrame.Angles(0, math.rad(90), 0), weapon.Color, Enum.Material.Neon, Enum.PartType.Cylinder)
		end
		if look >= 7 then
			local orb = 0.5 + (look - 7) * 0.12
			piece(tool, handle, Vector3.one * orb, CFrame.new(0, 0.55, barrelZ - barrelLength / 2), weapon.Color, if look >= 9 then Enum.Material.ForceField else Enum.Material.Neon, Enum.PartType.Ball)
		end
	else
		piece(tool, handle, Vector3.new(barrelLength, 0.18, 0.18), CFrame.new(0, 0.6, barrelZ) * CFrame.Angles(0, math.rad(90), 0), Color3.fromRGB(80, 80, 85), nil, Enum.PartType.Cylinder)
	end
	if look >= 2 then
		-- Magazine
		piece(tool, handle, Vector3.new(0.25, 0.6, 0.3), CFrame.new(0, 0.1, -length * 0.55), dark)
	end

	local muzzle = Instance.new("Attachment")
	muzzle.Name = "Muzzle"
	muzzle.Position = Vector3.new(0, 0.6, -length + 0.3 - barrelLength)
	muzzle.Parent = handle

	tool.Grip = CFrame.new(0, -0.1, 0)
	return tool
end

export type ShotContext = {
	Player: Player,
	Weapon: Config.Weapon,
	Raid: GnomeService.Raid,
	Execute: number?, -- skill: extra damage share against gnomes below half health
}

local function muzzleOf(character: Model): Vector3?
	local tool = character:FindFirstChild(CombatService.ToolName)
	local handle = tool and tool:FindFirstChild("Handle")
	local muzzle = handle and handle:FindFirstChild("Muzzle") :: Attachment?
	return if muzzle then muzzle.WorldPosition else nil
end

-- Returns the muzzle and impact points for the tracer, or nil if the shot was refused.
-- Executioner: extra damage to a gnome already below half health
local function finisher(ctx: ShotContext, g: GnomeService.Gnome): number
	return if ctx.Execute and g.Health < g.MaxHealth * 0.5 then 1 + ctx.Execute else 1
end

function CombatService.Fire(ctx: ShotContext, aim: any, claimed: any): (Vector3?, Vector3?)
	local character = ctx.Player.Character
	if not character or typeof(aim) ~= "Vector3" then
		return nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not humanoid or humanoid.Health <= 0 or not root then
		return nil, nil
	end
	if aim.X ~= aim.X or aim.Y ~= aim.Y or aim.Z ~= aim.Z then
		return nil, nil
	end
	local origin = muzzleOf(character)
	if not origin or (origin - root.Position).Magnitude > 8 then
		return nil, nil
	end
	-- Shoot from inside the body so the barrel can't poke through a rack
	local eye = root.Position + Vector3.new(0, 1.5, 0)

	local weapon = ctx.Weapon
	local raid = ctx.Raid
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }

	if weapon.Cone then
		-- Scatterguns: everything inside the cone and in range takes the hit
		local dir = (aim - eye) * Vector3.new(1, 0, 1)
		if dir.Magnitude < 0.1 then
			return nil, nil
		end
		dir = dir.Unit
		local cosCone = math.cos(math.rad(weapon.Cone))
		local hit = {}
		for _, g in raid.Gnomes do
			local offset = (g.Root.Position - eye) * Vector3.new(1, 0, 1)
			local d = offset.Magnitude
			if g.Alive and d <= weapon.Range and (d < 5 or offset.Unit:Dot(dir) >= cosCone) then
				table.insert(hit, g)
			end
		end
		for _, g in hit do
			GnomeService.Damage(raid, g, weapon.Damage * finisher(ctx, g))
		end
		return origin, origin + dir * weapon.Range
	end

	-- Trust the client's target if it is plausible: a live gnome near the aim
	-- point, in range, with nothing solid in between.
	local claimedGnome = if typeof(claimed) == "Instance" then GnomeService.Find(raid, claimed) else nil
	if claimedGnome and claimedGnome.Alive then
		local target = claimedGnome.Root.Position
		local tolerance = if claimedGnome.Kind.Id == "Tank" then 12 else 6 * claimedGnome.Kind.Scale
		if claimedGnome.Fly then
			tolerance = 6 + GnomeService.BodyRadius(claimedGnome) * 1.6 -- a zeppelin is a long way from end to end
		end
		local dist = (target - eye).Magnitude
		if (aim - target).Magnitude <= tolerance and dist <= weapon.Range then
			local wallParams = RaycastParams.new()
			wallParams.FilterType = Enum.RaycastFilterType.Exclude
			wallParams.FilterDescendantsInstances = { character, GnomeService.Folder(raid) }
			local wall = Workspace:Raycast(eye, (aim - eye).Unit * math.max((aim - eye).Magnitude - 1, 0), wallParams)
			if not wall then
				if weapon.Splash > 0 then
					GnomeService.DamageArea(raid, aim, weapon.Splash, weapon.Damage)
				else
					GnomeService.Damage(raid, claimedGnome, weapon.Damage * finisher(ctx, claimedGnome))
				end
				return origin, aim
			end
		end
	end

	-- Otherwise trace it ourselves
	local dir = aim - eye
	if dir.Magnitude < 0.1 then
		return nil, nil
	end
	dir = dir.Unit * weapon.Range
	local result = Workspace:Raycast(eye, dir, params)
	local hitPos = if result then result.Position else eye + dir
	if weapon.Splash > 0 and result then
		GnomeService.DamageArea(raid, hitPos, weapon.Splash, weapon.Damage)
	elseif result then
		local g = GnomeService.Find(raid, result.Instance)
		if g then
			GnomeService.Damage(raid, g, weapon.Damage * finisher(ctx, g))
		end
	end
	return origin, hitPos
end

return CombatService
