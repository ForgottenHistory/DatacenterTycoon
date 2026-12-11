--!strict
-- Hamster wheels: the server builds them, this spins the wheel and makes the
-- hamster inside scamper. Speed comes from the hamster's "Spin" attribute.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local spinners: { [Model]: CFrame } = {}
local runners: { [Model]: CFrame } = {}

local function track(tag: string, list: { [Model]: CFrame })
	local function add(inst: Instance)
		if inst:IsA("Model") then
			list[inst] = inst:GetPivot()
		end
	end
	for _, inst in CollectionService:GetTagged(tag) do
		add(inst)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(add)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(function(inst)
		list[inst :: Model] = nil
	end)
end
track("HamsterSpin", spinners)
track("HamsterRun", runners)

RunService.RenderStepped:Connect(function()
	local now = os.clock()
	for spinner, base in spinners do
		local spin = (spinner:GetAttribute("Spin") :: number?) or 0
		if spin > 0 and spinner.Parent then
			spinner:PivotTo(base * CFrame.Angles(0, 0, -((now * spin * 2.2) % (2 * math.pi))))
		end
	end
	for runner, base in runners do
		local spin = (runner:GetAttribute("Spin") :: number?) or 1
		if runner.Parent then
			local t = now * spin * 9
			runner:PivotTo(base * CFrame.new(math.sin(t * 0.31) * 0.12, math.abs(math.sin(t)) * 0.16, 0) * CFrame.Angles(0, 0, math.sin(t) * 0.14))
		end
	end
end)
