--!strict
-- Small 2D sound effects for building, played through the Audio API.

local SoundService = game:GetService("SoundService")

local ASSETS = {
	Pick = "rbxasset://sounds/clickfast.wav", -- crates on and off the pallet
	Slot = "rbxasset://sounds/switch.wav", -- part onto its rails, an assembly step
	Seat = "rbxasset://sounds/snap.mp3", -- part pushed home, cable plugged in
	Grab = "rbxasset://sounds/SWITCH3.wav", -- cable end picked up
	Online = "rbxasset://sounds/electronicpingshort.wav", -- income went up
}

local Sfx = {}

local output = Instance.new("AudioDeviceOutput")
output.Name = "BuildSfxOutput"
output.Parent = SoundService

local players: { [string]: AudioPlayer } = {}
for name, asset in ASSETS do
	local player = Instance.new("AudioPlayer")
	player.Name = "BuildSfx_" .. name
	player.Asset = asset
	player.Volume = 0.6
	player.Parent = SoundService
	local wire = Instance.new("Wire")
	wire.SourceInstance = player
	wire.TargetInstance = output
	wire.Parent = player
	players[name] = player
end

function Sfx.Play(name: string)
	local player = players[name]
	if player then
		player.TimePosition = 0
		player:Play()
	end
end

return Sfx
