-- Copy to data/script/my_confirm.lua and load with:
--   /ls my_confirm.lua      (or: Toribash --script my_confirm.lua)
-- A modal confirmation dialog (backdrop blocks the whole window while open).

local UI = require("toriui.ui")
local ui = UI.scope("example_confirm")

ui:confirm({
	id = "example_confirm", title = "Delete item?", message = "This cannot be undone.",
	confirmText = "Delete", cancelText = "Cancel",
	onConfirm = function() echo("confirmed: deleted") end,
	onCancel = function() echo("cancelled") end,
	onClose = function() ui:cleanup() end,
})
