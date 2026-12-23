-- Copy to data/script/my_window.lua and load with:
--   /ls my_window.lua       (or: Toribash --script my_window.lua)
-- A draggable window containing a scrollable list and a hover tooltip.

local UI = require("toriui.ui")
local ui = UI.scope("example_window")

local win = ui:window({
	id = "example_window", title = "Pick a map", x = 120, y = 100, width = 360, height = 300,
	showClose = true, onClose = function() ui:cleanup() end,
})

local maps = {}
for i = 1, 12 do
	maps[i] = "Map " .. tostring(i)
end

local list = ui:list({
	parent = win, id = "example_map_list", x = 16, y = 44, width = 328, height = 180,
	rowHeight = 30, items = maps,
	onSelect = function(value, index)
		echo("selected " .. tostring(value) .. " (" .. tostring(index) .. ")")
	end,
})

ui:tooltip({ id = "example_tooltip", text = "Scroll for more maps", target = list })

ui:button({
	parent = win, id = "example_ok", text = "OK",
	x = 228, y = 246, width = 116, height = 36,
	onClick = function()
		echo("map: " .. tostring(list:getValue()))
		ui:cleanup()
	end,
})
