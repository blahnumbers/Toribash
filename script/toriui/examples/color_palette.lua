-- Copy to data/script/my_palette.lua and load with:
--   /ls my_palette.lua    (or: Toribash --script my_palette.lua)
-- Then type /palette in chat to toggle the panel. `/palette` is not a built-in
-- command, so it reaches Lua through the "command" hook (see AGENT_GUIDE.md,
-- "Chat commands") and this script consumes it by returning 1.
--
-- Pick a target (Force / Relax / Gradient Primary / Gradient Secondary), then
-- click a swatch to apply that color to player 0. The colors worn when the
-- palette is first opened are snapshotted: Restore puts every joint's
-- force/relax colors back exactly, and restores the snapped gradient colors
-- globally. (Gradient setters apply to every gradient-bearing bodypart at
-- once and there is no per-bodypart gradient setter, so differing per-part
-- gradients cannot be restored individually.) Closing the window only hides
-- it; script unload removes the command hook and the whole scope (elements +
-- hooks) via the scope's own unload handling.

local UI = require("toriui.ui")
local ui = UI.scope("color_palette")

local PLAYER = 0
local SET_NAME = "color_palette_cmd"

-- Ids 77..94 (COLORS.TEXT .. COLORS.MSG_URLSEL) are the legacy UI/chat color
-- block, not wearable tori colors, so the grid skips them (0 is offered
-- separately as "None (default)"). The count is never hardcoded: new colors
-- may be appended to COLORS.NUM_COLORS.
local UI_COLOR_FIRST = 77
local UI_COLOR_LAST = 94

local TARGETS = {
	{ id = "force",          label = "Force" },
	{ id = "relax",          label = "Relax" },
	{ id = "grad_primary",   label = "Grad Primary" },
	{ id = "grad_secondary", label = "Grad Secondary" },
}

local window = nil
local statusLabel = nil
local targetButtons = {}
local target = "force"
local snapshot = nil

local function clamp01(v)
	v = tonumber(v) or 0
	if (v < 0) then return 0 end
	if (v > 1) then return 1 end
	return v
end

local function colorName(colorid)
	if (colorid == 0) then return "None (default)" end
	local ok, info = pcall(get_color_info, colorid)
	if (ok and type(info) == "table") then
		return tostring(info.game_name or info.name or ("#" .. colorid))
	end
	return "#" .. tostring(colorid)
end

local function setStatus(text)
	if (statusLabel and not statusLabel.destroyed) then
		statusLabel:setText(text)
	end
end

-- Snapshot every joint's force/relax colors and the gradient colors once.
-- get_player_colors() is 0-based: joints[0] is the neck, bodies[3] is the
-- stomach -- a bodypart the gradient setters actually update (they skip
-- bodies[0], the head). The engine has no per-bodypart gradient setter, so
-- only bodies[3]'s gradient pair can be captured as the global gradient.
local function takeSnapshot()
	if (snapshot ~= nil) then return snapshot end
	local ok, colors = pcall(get_player_colors, PLAYER)
	if (not ok or type(colors) ~= "table" or type(colors.joints) ~= "table"
			or type(colors.bodies) ~= "table") then
		return nil
	end
	local joints = {}
	for joint, values in pairs(colors.joints) do
		if (type(joint) == "number" and type(values) == "table") then
			joints[joint] = {
				force = tonumber(values.force) or 0,
				relax = tonumber(values.relax) or 0,
			}
		end
	end
	local stomach = colors.bodies[3] or {}
	snapshot = {
		joints = joints,
		gradPrimary = tonumber(stomach.primary) or 0,
		gradSecondary = tonumber(stomach.secondary) or 0,
	}
	return snapshot
end

local function applyColor(colorid)
	local ok, err
	if (target == "force") then
		ok, err = pcall(set_joint_force_color, PLAYER, colorid)
	elseif (target == "relax") then
		ok, err = pcall(set_joint_relax_color, PLAYER, colorid)
	elseif (target == "grad_primary") then
		ok, err = pcall(set_gradient_primary_color, PLAYER, colorid)
	else
		ok, err = pcall(set_gradient_secondary_color, PLAYER, colorid)
	end
	if (not ok) then
		setStatus("Could not apply color: " .. tostring(err))
		return
	end
	local label = "?"
	for _, t in ipairs(TARGETS) do
		if (t.id == target) then label = t.label end
	end
	setStatus(label .. " = " .. colorName(colorid) .. " (" .. tostring(colorid) .. ")")
end

local function selectTarget(newTarget)
	target = newTarget
	for id, btn in pairs(targetButtons) do
		if (not btn.destroyed) then
			btn.bgColor = (id == target) and { 0.30, 0.45, 0.80, 1 } or { 0.25, 0.25, 0.25, 1 }
		end
	end
	local label = target
	for _, t in ipairs(TARGETS) do
		if (t.id == target) then label = t.label end
	end
	setStatus("Target: " .. label .. " -- click a swatch")
end

local function restoreSnapshot()
	local snap = takeSnapshot()
	if (snap == nil) then
		setStatus("Nothing to restore (no player colors available)")
		return
	end
	-- Restore each joint individually. set_joint_color(player, relax, force,
	-- joint): relax comes first (the opposite order of get_joint_colors).
	for joint, values in pairs(snap.joints or {}) do
		pcall(set_joint_color, PLAYER, values.relax, values.force, joint)
	end
	-- Gradient setters apply to every gradient-bearing bodypart at once, so
	-- this restores the snapshot pair globally. (Not
	-- set_gradient_color(player, 0, 0): it early-returns when the head entry
	-- already is (0, 0) and would leave other parts unchanged.)
	pcall(set_gradient_primary_color, PLAYER, snap.gradPrimary)
	pcall(set_gradient_secondary_color, PLAYER, snap.gradSecondary)
	setStatus("Restored joint colors; gradients restored globally (per-part gradient differences are not restorable)")
end

local function buildPanel()
	local columns, swatch, gap, pad = 16, 24, 4, 16
	local gridTop = 104
	local numColors = tonumber(COLORS and COLORS.NUM_COLORS) or 0
	local swatchIds = {}
	for colorid = 1, numColors - 1 do
		if (colorid < UI_COLOR_FIRST or colorid > UI_COLOR_LAST) then
			swatchIds[#swatchIds + 1] = colorid
		end
	end
	local rows = math.ceil(#swatchIds / columns)
	local gridHeight = rows * (swatch + gap) - gap
	local bottomRowY = gridTop + gridHeight + 8
	local winWidth = columns * (swatch + gap) - gap + pad * 2
	local win = ui:window({
		id = "color_palette_window",
		title = "Player colors (/palette)",
		width = winWidth,
		height = bottomRowY + 44,
		showClose = true, -- the X button hides the window; it does not destroy it
	})
	window = win

	for i, t in ipairs(TARGETS) do
		targetButtons[t.id] = ui:button({
			parent = win, id = "color_palette_target_" .. t.id, text = t.label,
			x = pad + (i - 1) * 112, y = 40, width = 104, height = 28,
			onClick = function() selectTarget(t.id) end,
		})
	end

	statusLabel = ui:label({
		parent = win, id = "color_palette_status",
		text = "Click a target, then a swatch", x = pad, y = 74,
		width = winWidth - pad * 2, height = 22, font = FONTS.MEDIUM,
	})

	for i, colorid in ipairs(swatchIds) do
		local col = (i - 1) % columns
		local row = math.floor((i - 1) / columns)
		local rgba = get_color_rgba(colorid)
		-- Components can exceed 1 (glow colors); clamp for the UI swatch.
		local bg = { clamp01(rgba[1]), clamp01(rgba[2]), clamp01(rgba[3]), 1 }
		ui:button({
			parent = win, id = "color_palette_swatch_" .. tostring(colorid), text = "",
			role = "colorSwatch", label = colorName(colorid),
			x = pad + col * (swatch + gap), y = gridTop + row * (swatch + gap),
			width = swatch, height = swatch, bgColor = bg,
			hoverColor = bg, pressedColor = bg,
			onClick = function() applyColor(colorid) end,
		})
	end

	ui:button({
		parent = win, id = "color_palette_none", text = "None (0)",
		x = pad, y = bottomRowY, width = 120, height = 32,
		onClick = function() applyColor(0) end,
	})
	ui:button({
		parent = win, id = "color_palette_restore", text = "Restore",
		x = pad + 128, y = bottomRowY, width = 120, height = 32,
		onClick = restoreSnapshot,
	})
	ui:button({
		parent = win, id = "color_palette_close", text = "Close",
		x = pad + 256, y = bottomRowY, width = 120, height = 32,
		onClick = function() win:close() end,
	})

	selectTarget("force")
	win:hide() -- built hidden; the /palette toggle opens it
	return win
end

local function onCommand(command)
	local name = tostring(command or ""):match("^(%S+)")
	if (name == nil or name:lower() ~= "palette") then
		return 0 -- not ours: let the command fall through to the server / "Unknown command"
	end
	if (window == nil or window.destroyed) then
		buildPanel()
	end
	takeSnapshot()
	if (window:isOpen()) then
		window:close()
	else
		window:open()
	end
	return 1 -- consume: no "Unknown command" message, nothing sent to the server
end

-- scope:addHook is add_hook with scope bookkeeping: cleanup()/script unload
-- removes it again automatically. (Plain form: add_hook("command", SET_NAME, onCommand).)
ui:addHook("command", onCommand, SET_NAME)
