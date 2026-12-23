-- In-game smoke test for the agent-friendly UI layer.
-- Run via the Scripts menu / `/ls toriui/uitest_smoke.lua` or
-- `--script toriui/uitest_smoke.lua`. Leaves the panel up so its tree can be
-- inspected through the automation bridge; reloading/unloading the script
-- cleans it up through the scope's unload hook.

local UI = require("toriui.ui")
local T = require("toriui.uitest")

local ui = UI.scope("uitest_smoke")
local clicks = 0
local last_change = nil

local panel = ui:panel({ id = "smoke_panel", x = 120, y = 120, width = 360, height = 280 })
local label = ui:label({ parent = panel, id = "smoke_label", text = "Agent UI Smoke Test", x = 24, y = 16, width = 312, height = 28, font = FONTS.MEDIUM })
local button = ui:button({
	parent = panel, id = "smoke_button", text = "Click me", x = 24, y = 60, width = 312, height = 44,
	onClick = function() clicks = clicks + 1 end,
})
local input = ui:textInput({
	parent = panel, id = "smoke_input", value = "hello", x = 24, y = 116, width = 312, height = 40,
	onChange = function(v) last_change = v end,
})
local toggle = ui:toggle({
	parent = panel, id = "smoke_toggle", text = "Enabled", checked = false,
	x = 24, y = 170, width = 312, height = 36,
})

T.reset()
T.silent = true
local passed, failed = T.runAll({
	{ name = "elements exist", fn = function()
		T.assertTrue(UIElement.find("smoke_panel") == panel, "panel id lookup")
		T.assertTrue(UIElement.find("smoke_label") == label, "label id lookup")
		T.assertEqual(T.getText("smoke_button"), "Click me")
		T.assertEqual(T.getValue("smoke_input"), "hello")
		T.assertEqual(T.getValue("smoke_toggle"), false)
	end },
	{ name = "button click", fn = function()
		T.assertEqual(T.click("smoke_button"), true)
		T.assertEqual(clicks, 1)
	end },
	{ name = "text input", fn = function()
		T.assertTrue(T.typeText("smoke_input", "!") ~= false, "typeText return")
		T.assertEqual(T.getText("smoke_input"), "hello!")
		T.assertEqual(last_change, "hello!")
		T.setValue("smoke_input", "replaced")
		T.assertEqual(T.getValue("smoke_input"), "replaced")
	end },
	{ name = "toggle", fn = function()
		T.assertEqual(T.click("smoke_toggle"), true)
		T.assertEqual(T.getValue("smoke_toggle"), true)
		T.assertEqual(T.getText("smoke_toggle"), "[x] Enabled")
	end },
	{ name = "introspection", fn = function()
		local tree = T.tree(ui.globalid)
		T.assertTrue(type(tree) == "table" and #tree >= 1, "tree exists")
		T.assertEqual(tree[1].id, "smoke_panel")
		local state = T.getState("smoke_button")
		T.assertEqual(state.id, "smoke_button")
		T.assertEqual(state.role, "button")
		local found = T.findInTree(tree, "smoke_input")
		T.assertTrue(found ~= nil, "findInTree")
	end },
})

echo("[uitest] " .. tostring(passed) .. " passed, " .. tostring(failed) .. " failed")
if failed > 0 then
	echo("[uitest] results: " .. T.report())
else
	echo("[uitest] " .. T.report())
end

-- `--test <script>` runs this in test mode: report the result and exit with
-- code 0 (all passed) or 1 (failures) instead of staying open.
if (type(_G.agent_test_mode) == "function" and _G.agent_test_mode()) then
	T.finish(passed, failed)
end
