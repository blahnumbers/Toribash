-- Copy to data/script/my_panel.lua and load with:
--   /ls my_panel.lua        (or: Toribash --script my_panel.lua)
-- Demonstrates panels, labels, text inputs, sliders, dropdowns, toggles and
-- buttons. The scope cleans everything up when another script loads, or when
-- Close/Save calls ui:cleanup().

local UI = require("toriui.ui")
local ui = UI.scope("example_panel")

local panel = ui:panel({ id = "example_panel_root", x = 80, y = 80, width = 360, height = 320 })

ui:label({
	parent = panel, id = "example_title", text = "Settings",
	x = 16, y = 12, width = 328, height = 28, font = FONTS.MEDIUM,
})

local name = ui:textInput({
	parent = panel, id = "example_name", value = "Player", placeholder = "Name",
	x = 16, y = 48, width = 328, height = 34,
})

local volume = ui:slider({
	parent = panel, id = "example_volume", min = 0, max = 100, step = 5, value = 50,
	x = 16, y = 94, width = 328, height = 24,
	onChange = function(value) echo("volume: " .. tostring(value)) end,
})

local mode = ui:dropdown({
	parent = panel, id = "example_mode",
	options = { "Normal", "Fast", "Slow" }, value = "Normal",
	x = 16, y = 130, width = 328, height = 32,
})

local enabled = ui:toggle({
	parent = panel, id = "example_enabled", text = "Enabled", checked = true,
	x = 16, y = 172, width = 328, height = 30,
})

ui:button({
	parent = panel, id = "example_save", text = "Save",
	x = 16, y = 218, width = 156, height = 36,
	onClick = function()
		echo("saved name=" .. tostring(name:getValue())
			.. " volume=" .. tostring(volume:getValue())
			.. " mode=" .. tostring(mode:getValue())
			.. " enabled=" .. tostring(enabled:getValue()))
		ui:cleanup()
	end,
})

ui:button({
	parent = panel, id = "example_close", text = "Close",
	x = 188, y = 218, width = 156, height = 36,
	onClick = function() ui:cleanup() end,
})
