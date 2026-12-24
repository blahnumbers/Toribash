-- In-game UI test example. In a TB_TESTS test build, run with the --test runner:
--   Toribash --test toriui/examples/test_panel.lua
-- Exits with code 0 when every test passes, 1 otherwise.
-- (Without --test, T.finish does nothing; load it with /ls to inspect it.)

local UI = require("toriui.ui")
local T = require("toriui.uitest")
local ui = UI.scope("example_test")
local state = { clicks = 0, value = "hello" }

local panel = ui:panel({ id = "example_test_root", x = 100, y = 100, width = 340, height = 320 })
ui:button({
	parent = panel, id = "example_test_button", text = "Click",
	x = 16, y = 16, width = 308, height = 34,
	onClick = function() state.clicks = state.clicks + 1 end,
})
ui:textInput({
	parent = panel, id = "example_test_input", value = "hello",
	x = 16, y = 60, width = 308, height = 34,
	onChange = function(value) state.value = value end,
})
ui:slider({
	parent = panel, id = "example_test_slider", min = 0, max = 100, step = 5, value = 20,
	x = 16, y = 104, width = 308, height = 24,
})
ui:dropdown({
	parent = panel, id = "example_test_dropdown", options = { "a", "b", "c" }, value = "a",
	x = 16, y = 140, width = 308, height = 32,
})
ui:list({
	parent = panel, id = "example_test_list", x = 16, y = 182, width = 308, height = 96,
	rowHeight = 32, items = { "Row 1", "Row 2", "Row 3" },
})

T.reset()
T.silent = true
local passed, failed = T.runAll({
	{ name = "button click", fn = function()
		T.assertTrue(T.click("example_test_button"))
		T.assertEqual(state.clicks, 1)
	end },
	{ name = "text input", fn = function()
		T.assertEqual(T.getValue("example_test_input"), "hello")
		T.assertTrue(T.typeText("example_test_input", "!"))
		T.assertEqual(state.value, "hello!")
	end },
	{ name = "slider", fn = function()
		local slider = T.mustFind("example_test_slider")
		slider:setValue(75)
		T.assertEqual(slider:getValue(), 75)
	end },
	{ name = "dropdown", fn = function()
		local dropdown = T.mustFind("example_test_dropdown")
		dropdown:openList()
		T.assertTrue(dropdown:isOpen())
		T.click("example_test_dropdown_opt_2")
		T.assertEqual(dropdown:getValue(), "b")
		T.assertTrue(not dropdown:isOpen())
	end },
	{ name = "list", fn = function()
		local list = T.mustFind("example_test_list")
		list:setValue("Row 2")
		T.assertEqual(list:getValue(), "Row 2")
	end },
}, { exit = true })

echo("[example_test] " .. tostring(passed) .. " passed, " .. tostring(failed) .. " failed")
