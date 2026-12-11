--!strict
-- Plays combat effects the server broadcasts (other players' shots, gnome
-- gunfire, tank shells, kills). Your own shots are drawn instantly by Main.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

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
				Sfx.PlayAt("Cannon", from, 1.4)
				Sfx.PlayAt("Explosion", to, 1.2)
			else
				Sfx.PlayAt("Pistol", from)
			end
		end
	elseif kind == "EnemyTracer" then
		Fx.Tracer(args[1], args[2], ENEMY, 0.1)
		Sfx.PlayAt("Pistol", args[1], 1.5) -- gnome guns are small and snappy
	elseif kind == "Shell" then
		Fx.Shell(args[1], args[2], args[3], args[4])
		Sfx.PlayAt("Cannon", args[1])
		local target, flight = args[2], args[3]
		task.delay(flight, function()
			Sfx.PlayAt("Explosion", target)
		end)
	elseif kind == "Poof" then
		Fx.Poof(args[1], args[2], args[3])
		Sfx.PlayAt(if args[3] then "Explosion" else "GnomeDie", args[1], if args[3] then 0.8 else 0.9 + math.random() * 0.3)
	elseif kind == "Blink" then
		Fx.Blink(args[1], args[2])
	elseif kind == "Burrow" then
		Fx.Burrow(args[1], args[2], args[3])
		Sfx.PlayAt("Explosion", args[1], 0.45)
	elseif kind == "Erupt" then
		Fx.Erupt(args[1], args[2])
		Sfx.PlayAt("Explosion", args[1], 1.5)
	elseif kind == "Boom" then
		Fx.Boom(args[1], args[2])
		Sfx.PlayAt("Explosion", args[1])
	end
end)
