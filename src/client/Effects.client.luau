--!strict
-- Plays combat effects the server broadcasts (other players' shots, gnome
-- gunfire, tank shells, kills). Your own shots are drawn instantly by Main.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Fx = require(script.Parent:WaitForChild("Fx"))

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
			end
		end
	elseif kind == "EnemyTracer" then
		Fx.Tracer(args[1], args[2], ENEMY, 0.1)
	elseif kind == "Shell" then
		Fx.Shell(args[1], args[2], args[3], args[4])
	elseif kind == "Poof" then
		Fx.Poof(args[1], args[2], args[3])
	elseif kind == "Boom" then
		Fx.Boom(args[1], args[2])
	end
end)
