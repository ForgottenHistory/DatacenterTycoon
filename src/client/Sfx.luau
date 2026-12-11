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
	ElevatorMusic = { Id = 137108680574992, Volume = 0.4 }, -- loops inside the elevator only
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
	-- your guns, one voice per tier (see GUNS below)
	Smg = { Id = 102520618160581, Volume = 0.45, Gap = 0.04 },
	Rifle = { Id = 122279072638336, Volume = 0.55, Gap = 0.04 },
	Minigun = { Id = 124416488940717, Volume = 0.45, Gap = 0.03 },
	Plasma = { Id = 102180401386422, Volume = 0.6, Gap = 0.05 },
	Rail = { Id = 112257085326067, Volume = 0.65, Gap = 0.08 },
	Antimatter = { Id = 79189363858727, Volume = 0.5, Gap = 0.04 },
	Singularity = { Id = 124943941810828, Volume = 0.8, Gap = 0.1 },
	Chrono = { Id = 81441135290190, Volume = 0.5, Gap = 0.05 },
	Eraser = { Id = 123861090873841, Volume = 0.85, Gap = 0.1 },
	-- the side arms
	Shotgun = { Id = 82778586645812, Volume = 0.7, Gap = 0.08 },
	Grenade = { Id = 118374655250952, Volume = 0.7, Gap = 0.08 },
	Marksman = { Id = 105622795701456, Volume = 0.7, Gap = 0.1 },
	Flak = { Id = 76066976875308, Volume = 0.7, Gap = 0.08 },
	Rocket = { Id = 101268516464841, Volume = 0.7, Gap = 0.08 },
	Arc = { Id = 113154541328617, Volume = 0.5, Gap = 0.05 },
	Gauss = { Id = 111994396906345, Volume = 0.75, Gap = 0.1 },
	Nova = { Id = 88715924152689, Volume = 0.7, Gap = 0.08 },
	-- later turrets
	Beam = { Id = 74740275845755, Volume = 0.6, Gap = 0.3 },
	Thunder = { Id = 119408806232883, Volume = 0.8, Gap = 0.1 },
	Mortar = { Id = 94417365280443, Volume = 0.8, Gap = 0.08 },
	Thump = { Id = 90930025141025, Volume = 0.9, Gap = 0.1 },
	Orbital = { Id = 97759542640235, Volume = 0.9, Gap = 0.15 },
	TurretOn = { Id = 108765057732924, Volume = 0.6, Gap = 0.1 },
	-- later gnomes
	Burrow = { Id = 133362824266070, Volume = 0.8, Gap = 0.1 },
	Erupt = { Id = 77229887718815, Volume = 0.8, Gap = 0.08 },
	Latch = { Id = 99875119556649, Volume = 0.8, Gap = 0.3 },
	DemonDie = { Id = 129453340243809, Volume = 0.6, Gap = 0.06 },
	BossHorn = { Id = 101325992505280, Volume = 0.8 },
	BossDie = { Id = 74904413734616, Volume = 0.9 },
	Summon = { Id = 101199711784963, Volume = 0.7, Gap = 0.5 },
	Blink = { Id = 132573667258347, Volume = 0.5, Gap = 0.08 },
	Incoming = { Id = 131273894093685, Volume = 0.6, Gap = 0.15 },
	-- special waves
	WaveBlood = { Id = 122249398445719, Volume = 0.75 },
	WaveBlackout = { Id = 107867067595186, Volume = 0.75 },
	WaveGold = { Id = 129900865759662, Volume = 0.7 },
	WaveSwarm = { Id = 88880214172576, Volume = 0.7 },
	WaveTitan = { Id = 137050076515285, Volume = 0.8 },
	WaveGlitch = { Id = 137963070407566, Volume = 0.6 },
	-- Mr. Nil, the Matrix, the end of a raid
	BrokerArrive = { Id = 76941754346728, Volume = 0.7 },
	Buy = { Id = 117974010182764, Volume = 0.6 },
	Error = { Id = 106743731288933, Volume = 0.5, Gap = 0.15 },
	LevelUp = { Id = 75969038580298, Volume = 0.7 },
	Victory = { Id = 119130494366188, Volume = 0.6 },
}

-- Guns by tier: bullets, then plasma, then things that should not exist
local GUNS = { "Pistol", "Smg", "Rifle", "Minigun", "Plasma", "Rail", "Antimatter", "Singularity", "Chrono", "Eraser" }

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

-- The sound a gun of this tier makes.
function Sfx.Gun(tier: number?): string
	return GUNS[tier or 1] or "Pistol"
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
