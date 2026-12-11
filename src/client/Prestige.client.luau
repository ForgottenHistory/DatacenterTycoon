--!strict
-- Moves the parts of prestige gear that move (see server/PrestigeService):
-- joints named Spin turn on their Axis at Rate, joints named Flap beat.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local CULL_DISTANCE = 200

local gear: { [Instance]: { Motor6D } } = {}

local function refresh(model: Instance)
	local joints = {}
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") then
			table.insert(joints, d)
		end
	end
	gear[model] = joints
end

local function track(model: Instance)
	refresh(model)
	model.DescendantAdded:Connect(function(d)
		if d:IsA("Motor6D") and gear[model] then
			refresh(model) -- parts can stream in after the model
		end
	end)
end

CollectionService:GetInstanceAddedSignal("PrestigeGear"):Connect(track)
CollectionService:GetInstanceRemovedSignal("PrestigeGear"):Connect(function(model)
	gear[model] = nil
end)
for _, model in CollectionService:GetTagged("PrestigeGear") do
	track(model)
end

RunService.PreSimulation:Connect(function()
	local camera = Workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else Vector3.zero
	local t = os.clock()
	for model, joints in gear do
		if not model.Parent then
			gear[model] = nil
			continue
		end
		for _, joint in joints do
			local anchor = joint.Part0
			if not anchor or (anchor.Position - eye).Magnitude > CULL_DISTANCE then
				continue
			end
			if joint.Name == "Spin" then
				local axis = (joint:GetAttribute("Axis") :: Vector3?) or Vector3.yAxis
				joint.Transform = CFrame.fromAxisAngle(axis, t * ((joint:GetAttribute("Rate") :: number?) or 1))
			elseif joint.Name == "Flap" then
				local side = (joint:GetAttribute("Side") :: number?) or 1
				local beat = math.sin(t * ((joint:GetAttribute("Rate") :: number?) or 3))
				joint.Transform = CFrame.Angles(0, 0, side * (beat * ((joint:GetAttribute("Amp") :: number?) or 0.3) + 0.1))
			end
		end
	end
end)
