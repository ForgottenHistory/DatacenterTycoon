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

return Format
