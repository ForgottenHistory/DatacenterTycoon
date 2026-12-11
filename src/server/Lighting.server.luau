--!strict
-- Endless white void: flat, shadowless light from everywhere (no visible
-- fixtures) and white fog so the tile grid fades out into nothing.
-- (Atmosphere barely works under a roof, so this uses classic distance fog.)

local Lighting = game:GetService("Lighting")

Lighting.ClockTime = 12
Lighting.Brightness = 0
Lighting.Ambient = Color3.fromRGB(255, 255, 255)
Lighting.OutdoorAmbient = Color3.fromRGB(255, 255, 255)
Lighting.EnvironmentDiffuseScale = 0
Lighting.EnvironmentSpecularScale = 0
Lighting.GlobalShadows = false
Lighting.ExposureCompensation = 0.3

-- Remove outdoor effects. Atmosphere must go or it overrides the classic fog.
for _, child in Lighting:GetChildren() do
	if child:IsA("Sky") or child:IsA("SunRaysEffect") or child:IsA("DepthOfFieldEffect") or child:IsA("Atmosphere") then
		child:Destroy()
	end
end

Lighting.FogStart = 60
Lighting.FogEnd = 230 -- client/Environment draws the grid out to 240
Lighting.FogColor = Color3.fromRGB(255, 255, 255)

local bloom = Lighting:FindFirstChildOfClass("BloomEffect") or Instance.new("BloomEffect")
bloom.Intensity = 0.4
bloom.Size = 24
bloom.Threshold = 2
bloom.Parent = Lighting

local grade = Lighting:FindFirstChild("Grade") :: ColorCorrectionEffect? or Instance.new("ColorCorrectionEffect")
grade.Name = "Grade"
grade.Saturation = 0
grade.Contrast = 0.05
grade.TintColor = Color3.fromRGB(255, 255, 255)
grade.Parent = Lighting
