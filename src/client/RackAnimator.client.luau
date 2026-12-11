--!strict
-- Rack visuals the server only describes: parts sliding along their rails
-- while you push or pull them, the sag of a cable you're dragging, and the
-- blinking connector of an unplugged cable.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

type Slide = { Base: CFrame, Start: number, Duration: number, To: number }
local sliding: { [Model]: Slide } = {}

local function watch(sled: Instance)
	if not sled:IsA("Model") then
		return
	end
	local function update()
		local start = sled:GetAttribute("SlideStart") :: number?
		local current = sliding[sled]
		if start then
			sliding[sled] = {
				Base = if current then current.Base else sled:GetPivot(),
				Start = start,
				Duration = (sled:GetAttribute("SlideDuration") :: number?) or 1,
				To = (sled:GetAttribute("SlideTo") :: number?) or 0,
			}
		elseif current then
			-- Let go early: the part springs back to where it was
			sliding[sled] = nil
			if sled.Parent then
				sled:PivotTo(current.Base)
			end
		end
	end
	sled:GetAttributeChangedSignal("SlideStart"):Connect(update)
	update()
end

CollectionService:GetInstanceAddedSignal("Sled"):Connect(watch)
CollectionService:GetInstanceRemovedSignal("Sled"):Connect(function(sled)
	sliding[sled :: Model] = nil
end)
for _, sled in CollectionService:GetTagged("Sled") do
	watch(sled)
end

RunService.RenderStepped:Connect(function()
	local now = Workspace:GetServerTimeNow()
	for sled, slide in sliding do
		if not sled.Parent then
			sliding[sled] = nil
			continue
		end
		local alpha = math.clamp((now - slide.Start) / slide.Duration, 0, 1)
		-- Pushing meets resistance, then clicks home
		local eased = TweenService:GetValue(alpha, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
		sled:PivotTo(slide.Base * CFrame.new(0, 0, slide.To * eased))
	end

	-- A dragged cable hangs lower the further you pull it
	for _, beam in CollectionService:GetTagged("LiveCable") do
		if beam:IsA("Beam") and beam.Attachment0 and beam.Attachment1 then
			local from, hand = beam.Attachment0.WorldPosition, beam.Attachment1.WorldPosition
			local distance = (from - hand).Magnitude
			-- Out of the socket, then down to the floor and up into the hand.
			-- Short pulls (patch cables) just droop a little.
			local origin = Players.LocalPlayer:GetAttribute("PlotOrigin") :: Vector3?
			local floorY = (if origin then origin.Y else 0) + 1.15
			local drop = math.max(hand.Y - floorY, 0.3)
			beam.CurveSize0 = math.clamp(distance * 0.3, 0.3, 6)
			beam.CurveSize1 = math.min(distance * 0.35, drop)
		end
	end
end)

local RED = Color3.fromRGB(255, 60, 60)
local DARK = Color3.fromRGB(90, 25, 25)
task.spawn(function()
	local on = false
	while true do
		on = not on
		for _, part in CollectionService:GetTagged("WarnBlink") do
			if part:IsA("BasePart") then
				part.Color = if on then RED else DARK
			end
		end
		task.wait(0.35)
	end
end)
