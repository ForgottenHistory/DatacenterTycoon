--!strict
-- Sound effects, played through the Audio API. Play is 2D (your own hands and
-- gun), PlayAt is 3D (things happening out in the warehouse), SetLoop keeps a
-- looping sound running for as long as something asks for it.
-- The audio files live in assets/sfx and were uploaded as the ids below.

local ContentProvider = game:GetService("ContentProvider")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

type Def = { Id: number, Volume: number, Gap: number? }

local SOUNDS: { [string]: Def } = {
	-- building
	Pick = { Id = 89902145089578, Volume = 0.7 }, -- crate into your hands
	Drop = { Id = 101029689189765, Volume = 0.7 }, -- crate onto the pallet or floor
	Slot = { Id = 133817416394928, Volume = 0.6 }, -- part onto its rails
	Seat = { Id = 139661204844398, Volume = 0.8 }, -- part pushed home
	Grab = { Id = 78574203277987, Volume = 0.6 }, -- cable end picked up
	Plug = { Id = 125530250211051, Volume = 0.8 }, -- cable clicked into a port
	Assemble = { Id = 72335811941794, Volume = 0.6 }, -- one step of putting a rack kit together
	Online = { Id = 111088754271636, Volume = 0.55 }, -- income went up
	Hum = { Id = 71886136231355, Volume = 0.1 }, -- server room ambience
	-- combat
	Pistol = { Id = 93141320751580, Volume = 0.5, Gap = 0.04 },
	Sentry = { Id = 127179800924248, Volume = 0.45, Gap = 0.05 },
	Flame = { Id = 134039447184158, Volume = 0.6 },
	Tesla = { Id = 133417128708674, Volume = 0.6, Gap = 0.08 },
	Cannon = { Id = 79667733749507, Volume = 0.9, Gap = 0.08 },
	Explosion = { Id = 74626462816924, Volume = 0.9, Gap = 0.08 },
	Alarm = { Id = 101420373503806, Volume = 0.5 },
	GnomeDie = { Id = 107041553971846, Volume = 0.6, Gap = 0.06 },
	GnomeLaugh = { Id = 80281118690106, Volume = 0.7, Gap = 1.5 },
}

local VOICES_2D = 3 -- overlapping copies of one sound before the oldest is cut off
local VOICES_3D = 4

-- Volume by distance in studs: clear across your own floor, faint from a neighbour's
local ROLLOFF = { [0] = 1, [30] = 0.75, [90] = 0.35, [200] = 0.1, [350] = 0 }

local Sfx = {}

local output = Instance.new("AudioDeviceOutput")
output.Name = "SfxOutput"
output.Parent = SoundService

local folder = Instance.new("Folder")
folder.Name = "Sfx"
folder.Parent = SoundService

local function wire(from: Instance, to: Instance)
	local w = Instance.new("Wire")
	w.SourceInstance = from
	w.TargetInstance = to
	w.Parent = from
end

local function newPlayer(name: string, def: Def): AudioPlayer
	local player = Instance.new("AudioPlayer")
	player.Name = name
	player.Asset = "rbxassetid://" .. def.Id
	player.Volume = def.Volume
	player.Parent = folder
	return player
end

local function newEmitter(player: AudioPlayer): Attachment
	local at = Instance.new("Attachment")
	at.Name = "Sfx_" .. player.Name
	at.Parent = Workspace.Terrain
	local emitter = Instance.new("AudioEmitter")
	emitter:SetDistanceAttenuation(ROLLOFF)
	emitter.Parent = at
	wire(player, emitter)
	return at
end

type Voice = { Player: AudioPlayer, At: Attachment? }
type Pool = { Voices: { Voice }, Next: number }

local flat: { [string]: Pool } = {}
local spatial: { [string]: Pool } = {}
local lastPlayed: { [string]: number } = {}

local function tooSoon(name: string, def: Def): boolean
	local gap = def.Gap
	if not gap then
		return false
	end
	local now = os.clock()
	if now - (lastPlayed[name] or 0) < gap then
		return true
	end
	lastPlayed[name] = now
	return false
end

local function nextVoice(pools: { [string]: Pool }, name: string, def: Def, max: number, is3d: boolean): Voice
	local pool = pools[name]
	if not pool then
		pool = { Voices = {}, Next = 1 }
		pools[name] = pool
	end
	local voice = pool.Voices[pool.Next]
	if not voice then
		local player = newPlayer(name, def)
		if is3d then
			voice = { Player = player, At = newEmitter(player) }
		else
			wire(player, output)
			voice = { Player = player }
		end
		pool.Voices[pool.Next] = voice
	end
	pool.Next = pool.Next % max + 1
	return voice
end

local function start(voice: Voice, speed: number?)
	local player = voice.Player
	player.PlaybackSpeed = speed or 1
	player.TimePosition = 0
	player:Play()
end

-- Plays in your ears, wherever you are.
function Sfx.Play(name: string, speed: number?)
	local def = SOUNDS[name]
	if not def or tooSoon(name, def) then
		return
	end
	start(nextVoice(flat, name, def, VOICES_2D, false), speed)
end

-- Plays from a spot in the world.
function Sfx.PlayAt(name: string, position: Vector3, speed: number?)
	local def = SOUNDS[name]
	if not def or tooSoon(name, def) then
		return
	end
	local voice = nextVoice(spatial, name, def, VOICES_3D, true)
	if voice.At then
		voice.At.WorldPosition = position
	end
	start(voice, speed)
end

-- Loops: one per key, started and stopped by whoever owns the key.
local loops: { [any]: Voice } = {}

function Sfx.SetLoop(key: any, name: string, on: boolean, position: Vector3?)
	local voice = loops[key]
	if not on then
		if voice then
			loops[key] = nil
			voice.Player:Destroy()
			if voice.At then
				voice.At:Destroy()
			end
		end
		return
	end
	if not voice then
		local def = SOUNDS[name]
		if not def then
			return
		end
		local player = newPlayer(name, def)
		player.Looping = true
		if position then
			voice = { Player = player, At = newEmitter(player) }
		else
			wire(player, output)
			voice = { Player = player }
		end
		loops[key] = voice
		player:Play()
	end
	if voice.At and position then
		voice.At.WorldPosition = position
	end
end

-- Fetch everything up front so the first click isn't silent
task.spawn(function()
	local list: { Instance } = {}
	for name, def in SOUNDS do
		local player = newPlayer(name, def)
		player.Volume = 0
		table.insert(list, player)
	end
	pcall(function()
		ContentProvider:PreloadAsync(list)
	end)
	for _, player in list do
		player:Destroy()
	end
	Sfx.SetLoop("Ambience", "Hum", true)
end)

return Sfx
