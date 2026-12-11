--!strict

local Format = {}

local SUFFIXES = { "", "K", "M", "B", "T", "Qa", "Qi" }

-- 1234 -> "$1.23K", 2000 -> "$2K"
function Format.Money(n: number): string
	n = math.floor(n)
	if n < 1000 then
		return "$" .. tostring(n)
	end
	local value = n
	local i = 1
	while value >= 1000 and i < #SUFFIXES do
		value /= 1000
		i += 1
	end
	local text = string.format("$%.2f%s", value, SUFFIXES[i])
	text = (text:gsub("%.?0+(%a+)$", "%1"))
	return text
end

-- 1234 -> "1.23K"
function Format.Number(n: number): string
	return string.sub(Format.Money(n), 2)
end

-- 250 -> "250 W", 15000 -> "15 kW", 1500000 -> "1.5 MW"
function Format.Watts(n: number): string
	if n < 1000 then
		return `{math.floor(n)} W`
	elseif n < 1e6 then
		return (string.format("%.1f", n / 1000):gsub("%.0$", "")) .. " kW"
	end
	if n < 1e9 then
		return (string.format("%.1f", n / 1e6):gsub("%.0$", "")) .. " MW"
	end
	return (string.format("%.1f", n / 1e9):gsub("%.0$", "")) .. " GW"
end

return Format
