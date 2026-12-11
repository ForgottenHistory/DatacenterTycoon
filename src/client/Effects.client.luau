--!strict
-- Plays combat effects the server broadcasts (other players' shots, gnome
-- gunfire, tank shells, kills). Your own shots are drawn instantly by Main.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Config")) :: any
local Fx = require(script.Parent:WaitForChild("Fx"))
local Sfx = require(script.Parent:WaitForChild("Sfx"))

local player = Players.LocalPlayer
local remote = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Effects") :: RemoteEvent

local ENEMY = Color3.fromRGB(255, 60, 60)

remote.OnClientEvent:Connect(function(kind: string, ...: any)
	local args = { ... }
	if kind == "Tracer" then
		local shooter, from, to, color, splash = args[1], args[2], args[3], args[4], args[5]
		if shooter ~= player then
			Fx.Tracer(from, to, color)
			if splash and splash > 0 then
				Fx.Boom(to, splash, color)
				Sfx.PlayAt("Explosion", to, 1.2)
			end
			-- which gun was that? its tracer colour says
			local name, speed = Sfx.Gun(1), 1
			for _, weapon in Config.Weapons do
				if weapon.Color == color then
					name, speed = weapon.Sound or Sfx.Gun(weapon.Look), weapon.SoundSpeed or 1
				end
			end
			Sfx.PlayAt(name, from, speed)
		end
	elseif kind == "EnemyTracer" then
		Fx.Tracer(args[1], args[2], ENEMY, 0.1)
		Sfx.PlayAt("Pistol", args[1], 1.5) -- gnome guns are small and snappy
	elseif kind == "Shell" then
		Fx.Shell(args[1], args[2], args[3], args[4])
		Sfx.PlayAt("Cannon", args[1])
		local target, flight = args[2], args[3]
		if flight > 1.2 then
			-- long lobs: you hear it coming down
			task.delay(flight - 0.85, function()
				Sfx.PlayAt("Incoming", target)
			end)
		end
		task.delay(flight, function()
			Sfx.PlayAt("Explosion", target)
		end)
	elseif kind == "Bomb" then
		Fx.Bomb(args[1], args[2], args[3], args[4])
		local target, flight = args[2], args[3]
		Sfx.PlayAt("Incoming", target) -- you hear it whistle all the way down
		task.delay(flight, function()
			Sfx.PlayAt("Explosion", target)
		end)
	elseif kind == "Poof" then
		Fx.Poof(args[1], args[2], args[3])
		local voice = args[4]
		if voice == "Boss" then
			Sfx.PlayAt("BossDie", args[1])
			Sfx.PlayAt("Explosion", args[1], 0.6)
		elseif args[3] then
			Sfx.PlayAt("Explosion", args[1], 0.8)
		elseif voice == "Demon" then
			Sfx.PlayAt("DemonDie", args[1], 0.85 + math.random() * 0.3)
		else
			Sfx.PlayAt("GnomeDie", args[1], 0.9 + math.random() * 0.3)
		end
	elseif kind == "Blink" then
		Fx.Blink(args[1], args[2])
		Sfx.PlayAt("Blink", args[2], 0.9 + math.random() * 0.3)
	elseif kind == "Summon" then
		Sfx.PlayAt("Summon", args[1])
	elseif kind == "Burrow" then
		Fx.Burrow(args[1], args[2], args[3])
		Sfx.PlayAt("Burrow", args[1])
	elseif kind == "Erupt" then
		Fx.Erupt(args[1], args[2])
		Sfx.PlayAt("Erupt", args[1])
	elseif kind == "Boom" then
		Fx.Boom(args[1], args[2])
		Sfx.PlayAt("Explosion", args[1])
	end
end)
