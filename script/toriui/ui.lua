-- toriui/ui.lua
-- High-level, low-boilerplate facade over toriui.uielement (UIElement).
--
-- Usage:
--   local UI = require("toriui.ui")
--   local scope = UI.scope("my_window")
--   local win = scope:panel({ x = 120, y = 80, w = 360, h = 220, id = "win" })
--   local title = scope:label({ parent = win, x = 16, y = 12, text = "Hello" })
--   local name = scope:textInput({ parent = win, x = 16, y = 48, w = 328, h = 36,
--                                   placeholder = "Name",
--                                   onChange = function(v, elem) end })
--   local ok = scope:button({ parent = win, x = 16, y = 170, w = 160, h = 32,
--                             text = "OK", id = "ok",
--                             onClick = function(elem, btn, x, y) end })
--   local enabled = scope:toggle({ parent = win, x = 16, y = 100, text = "Enabled",
--                                  checked = true,
--                                  onChange = function(value, elem) end })
--
-- A scope owns its elements and hooks: elements are drawn from a `draw2d`
-- hook (registered lazily on the first root element) and everything is
-- killed/removed automatically on script `unload`, or manually via
-- `scope:cleanup()`.
--
-- Scope elements also receive pointer input while the new main menu is open
-- (`alwaysReceiveInput = true` on created elements) so panels/tests work
-- regardless of menu state. Opt out with
-- `UI.scope("name", { receiveInputOverMenu = false })` or per element with
-- `alwaysReceiveInput = false`.
--
-- Widget options are passed through to UIElement.new, with these conveniences:
--   * `x`/`y` are sugar for `pos = { x, y }`, `w`/`h` (or `width`/`height`)
--     for `size = { w, h }`. Named forms (`pos = { x = .., y = .. }`,
--     `size = { w = .., h = .. }`) are normalized to arrays for older cores.
--   * `id`, `role`, `label` and `meta` are passed through for use with the
--     core introspection/action APIs (UIElement.find, getTree, click, ...).
--   * Sensible defaults are filled in for panel/button/label/textInput/toggle.

local UI = {}

-- The core class is a global set by toriui.uielement; require it so this
-- module works standalone. Tolerate failure here (e.g. plain-Lua test
-- harnesses that stub the global later) and resolve it lazily instead.
pcall(require, "toriui.uielement")

local function UE()
	return _G.UIElement
end

local function gconst(name, fallback)
	local v = _G[name]
	if (v == nil) then
		return fallback
	end
	return v
end

local function defaultFont()
	local fonts = _G.FONTS
	return (fonts and fonts.MEDIUM) or 2
end

-- Unique globalid allocation. Starts far above ids used by system scripts.
local nextGlobalId = 900000
UI._nextGlobalId = nextGlobalId

function UI.allocateGlobalId()
	local id = nextGlobalId
	nextGlobalId = id + 1
	UI._nextGlobalId = nextGlobalId
	return id
end

-- ---------------------------------------------------------------------------
-- Small helpers
-- ---------------------------------------------------------------------------

local function shallowClone(t)
	local out = {}
	if (type(t) == "table") then
		for k, v in pairs(t) do
			out[k] = v
		end
	end
	return out
end

local function vec2(v)
	if (type(v) ~= "table") then
		return nil
	end
	local x = tonumber(v[1] or v.x)
	local y = tonumber(v[2] or v.y)
	if (x == nil and y == nil) then
		return nil
	end
	local out = { x or 0, y or 0 }
	local z = tonumber(v[3] or v.z)
	if (z ~= nil) then
		out[3] = z
	end
	return out
end

local function providedSize(opts)
	local sw, sh
	if (type(opts.size) == "table") then
		sw = opts.size[1] or opts.size.w or opts.size.width
		sh = opts.size[2] or opts.size.h or opts.size.height
	end
	sw = sw or opts.w or opts.width
	sh = sh or opts.h or opts.height
	return tonumber(sw), tonumber(sh)
end

local function defaultSizeFor(parent)
	if (type(parent) == "table" and type(parent.size) == "table") then
		local w = tonumber(parent.size.w or parent.size[1])
		local h = tonumber(parent.size.h or parent.size[2])
		if (w ~= nil or h ~= nil) then
			return w or 200, h or 40
		end
	end
	return 200, 40
end

local function paddingFromOpts(opts, defX, defY)
	local pad = opts.padding
	if (type(pad) == "number") then
		return pad, pad
	end
	if (type(pad) == "table") then
		return tonumber(pad[1] or pad.x or pad.w) or defX, tonumber(pad[2] or pad.y or pad.h) or defY
	end
	local x = tonumber(opts.paddingX or opts.padX) or defX
	local y = tonumber(opts.paddingY or opts.padY) or defY
	return x, y
end

local function fontFrom(opts)
	return opts.font or opts.fontId or opts.fontid or defaultFont()
end

local function alignFrom(opts, defAlign)
	return opts.align or opts.textAlign or defAlign
end

local function scaleFrom(opts)
	local s = opts.scale or opts.maxscale or opts.maxScale or opts.textScale
	return tonumber(s) or 1
end

local function shadowFrom(opts)
	if (type(opts.shadow) == "number") then
		return opts.shadow
	elseif (opts.shadow == true) then
		return 1
	end
	return nil
end

local function colorFrom(opts)
	return opts.color or opts.uiColor
end

local function shadowColorFrom(opts)
	return opts.shadowColor or opts.uiShadowColor
end

local function stripKeys(out, ...)
	for _, k in ipairs({ ... }) do
		out[k] = nil
	end
end

-- Facade-only text style keys are consumed by the adapted-text helpers in
-- this file; remove them before handing options to UIElement.new so strict
-- core option validation does not complain about unknown keys.
local function stripTextStyleKeys(out)
	stripKeys(out, "font", "fontId", "fontid", "align", "textAlign",
		"scale", "maxscale", "maxScale", "textScale", "minscale", "minScale",
		"shadow", "color", "intensity", "shadowIntensity",
		"baselineScale", "baselineHeight",
		"padding", "paddingX", "paddingY", "padX", "padY")
end

local function applyDefaults(out, defaults)
	for k, v in pairs(defaults) do
		if (out[k] == nil) then
			out[k] = v
		end
	end
	return out
end

-- Approximate pixel size of `text` at `fontId`/`scale`, including padding.
-- Uses get_string_length when available (same units uiText compares
-- against element width); falls back to a per-character estimate.
local _measureTextCache = {}
local _measureTextCacheCount = 0
local function measureText(text, fontId, scale, padX, padY)
	scale = tonumber(scale) or 1
	padX = tonumber(padX) or 4
	padY = tonumber(padY) or 2
	local rawText = tostring(text or "")
	local cacheKey = tostring(fontId) .. "\0" .. tostring(scale) .. "\0" .. padX .. "\0" .. padY .. "\0" .. rawText
	local cached = _measureTextCache[cacheKey]
	if (cached ~= nil) then
		return cached[1], cached[2]
	end
	local s = rawText:gsub("\\n", "\n")
	local longest = ""
	for line in string.gmatch(s .. "\n", "(.-)\n") do
		if (#line > #longest) then
			longest = line
		end
	end

	local measured = 0
	local g = _G.get_string_length
	if (type(g) == "function") then
		local ok, res = pcall(g, longest, fontId)
		if (ok and type(res) == "number" and res > 0) then
			measured = res
		end
	end
	if (measured <= 0) then
		measured = #longest * 8
	end

	local _, lineBreaks = string.gsub(s, "\n", "\n")
	local lines = lineBreaks + 1

	local fontMod = 2.4
	local getFontMod = _G.getFontMod
	if (type(getFontMod) == "function") then
		local ok, res = pcall(getFontMod, fontId)
		if (ok and type(res) == "number" and res > 0) then
			fontMod = res
		end
	end

	local width = measured * scale + padX * 2 + 2
	local height = fontMod * 10 * scale * lines + padY * 2
	local resultW = math.max(width, 8)
	local resultH = math.max(height, fontMod * 10 * scale)
	if (_measureTextCacheCount >= 1024) then
		_measureTextCache = {}
		_measureTextCacheCount = 0
	end
	_measureTextCache[cacheKey] = { resultW, resultH }
	_measureTextCacheCount = _measureTextCacheCount + 1
	return resultW, resultH
end

-- Hook registration that degrades to a tracked no-op when the host provides
-- no add_hook/remove_hook (e.g. plain-Lua unit tests with a stubbed core).
local function rawAddHook(event, name, fn)
	if (type(_G.add_hook) == "function") then
		_G.add_hook(event, name, fn)
		return true
	end
	return false
end

local function rawRemoveHook(event, name)
	if (type(_G.remove_hook) == "function") then
		pcall(_G.remove_hook, event, name)
		return true
	end
	return false
end

local function hookKey(event, name)
	return tostring(event) .. "\0" .. tostring(name)
end

-- Stores the adapted-text settings on the element (for setText fallbacks)
-- and draws `text` through UIElement.addAdaptedText when available.
local function applyAdaptedText(elem, text, cfg)
	cfg = cfg or {}
	local stored = {
		override = cfg.override or false,
		x = cfg.x or 0,
		y = cfg.y or 0,
		font = cfg.font or defaultFont(),
		align = cfg.align,
		maxscale = cfg.maxscale or 1,
		minscale = cfg.minscale,
		intensity = cfg.intensity,
		shadow = cfg.shadow,
		col1 = cfg.col1,
		col2 = cfg.col2,
		textfield = cfg.textfield or false,
		baselineScale = cfg.baselineScale
	}
	elem._uiAdapted = stored
	elem.text = text
	if (type(elem.addAdaptedText) == "function") then
		elem:addAdaptedText(stored.override, text, stored.x, stored.y, stored.font, stored.align,
			stored.maxscale, stored.minscale, stored.intensity, stored.shadow, stored.col1,
			stored.col2, stored.textfield, stored.baselineScale)
	end
	return elem
end

local function adaptedCfgFromOpts(opts, defAlign, defPadX, defPadY)
	local padX, padY = paddingFromOpts(opts, defPadX or 4, defPadY or 2)
	return {
		x = padX,
		y = padY,
		font = fontFrom(opts),
		align = alignFrom(opts, defAlign),
		maxscale = scaleFrom(opts),
		minscale = opts.minscale or opts.minScale,
		intensity = opts.intensity,
		shadow = shadowFrom(opts),
		col1 = colorFrom(opts),
		col2 = shadowColorFrom(opts),
		textfield = false,
		baselineScale = opts.baselineScale or opts.baselineHeight
	}
end

-- Sets an element's text preferring the core setText API (which reapplies
-- adapted text) when present; otherwise reapplies the stored adapted-text
-- settings from toriui.ui so labels/buttons/toggles still redraw.
local function setElemText(elem, text)
	if (type(elem) ~= "table") then
		return elem
	end
	if (text == nil) then
		text = ""
	else
		text = tostring(text)
	end
	-- A per-element raw setText (e.g. the toggle wrapper in this file)
	-- shadows the class method and must win.
	if (rawget(elem, "setText") ~= nil) then
		local ok = pcall(function() elem:setText(text) end)
		if (ok) then
			return elem
		end
	end
	-- Elements created through this facade store their adapted-text
	-- settings; reapplying them guarantees the display redraws even on
	-- cores whose setText only updates the underlying text field.
	if (elem._uiAdapted and not elem.textfield) then
		applyAdaptedText(elem, text, elem._uiAdapted)
		return elem
	end
	if (type(elem.setText) == "function") then
		local ok = pcall(function() elem:setText(text) end)
		if (ok) then
			if (elem.text == nil and not elem.textfield) then
				elem.text = text
			end
			return elem
		end
	end
	elem.text = text
	if (elem._uiAdapted) then
		applyAdaptedText(elem, text, elem._uiAdapted)
	end
	return elem
end

local function moveElement(elem, x, y)
	if (type(elem) ~= "table") then
		return elem
	end
	if (type(elem.moveTo) == "function") then
		local ok = pcall(function() elem:moveTo(x, y) end)
		if (ok) then
			return elem
		end
	end
	if (elem.parent) then
		elem.shift = elem.shift or {}
		elem.shift.x = x
		elem.shift.y = y
	else
		elem.pos = elem.pos or {}
		elem.pos.x = x
		elem.pos.y = y
	end
	if (type(elem.invalidatePosition) == "function") then
		pcall(function() elem:invalidatePosition() end)
	end
	return elem
end

local function elemSize(elem)
	local sz = (type(elem) == "table" and elem.size) or {}
	return tonumber(sz.w or sz[1]) or 0, tonumber(sz.h or sz[2]) or 0
end

-- Moves an element using absolute window coordinates, translating to the
-- parent-relative shift expected by UIElement:moveTo() for children.
local function moveElementAbsolute(elem, x, y)
	if (type(elem) ~= "table") then
		return elem
	end
	if (elem.parent) then
		local px = tonumber(elem.parent.pos and elem.parent.pos.x) or 0
		local py = tonumber(elem.parent.pos and elem.parent.pos.y) or 0
		return moveElement(elem, x - px, y - py)
	end
	return moveElement(elem, x, y)
end

local function setElementSize(elem, w, h)
	if (type(elem) ~= "table") then
		return elem
	end
	local curW, curH = elemSize(elem)
	w = tonumber(w) or curW
	h = tonumber(h) or curH
	if (type(elem.size) ~= "table") then
		elem.size = {}
	end
	elem.size.w = w
	elem.size.h = h
	if (type(elem.invalidatePosition) == "function") then
		pcall(function() elem:invalidatePosition() end)
	end
	return elem
end

-- Chains a legacy core handler (called as fn(btn, x, y)) with an extra
-- facade callback. Returns nil when neither exists so defaults stay intact.
local function chainHandler(orig, extra)
	if (orig == nil and extra == nil) then
		return nil
	end
	return function(btn, x, y)
		local res
		if (orig) then
			res = orig(btn, x, y)
		end
		if (extra) then
			local r = extra(btn, x, y)
			if (r ~= nil) then
				res = r
			end
		end
		return res
	end
end

-- btnHover uses (x, y) directly, unlike the button-down/up handlers.
local function hoverHandler(elem, orig, extra)
	if (orig == nil and extra == nil) then
		return nil
	end
	return function(x, y)
		local res
		if (orig) then
			res = orig(x, y)
		end
		if (extra) then
			local r = extra(elem, x, y)
			if (r ~= nil) then
				res = r
			end
		end
		return res
	end
end

local function assignHandlers(elem, handlers)
	if (type(elem.addMouseHandlers) == "function") then
		elem:addMouseHandlers(handlers.btnDown, handlers.btnUp, handlers.btnHover,
			handlers.btnRightUp, handlers.btnUpOutside)
	else
		for k, v in pairs(handlers) do
			if (v ~= nil) then
				elem[k] = v
			end
		end
	end
end

-- ---------------------------------------------------------------------------
-- Scope
-- ---------------------------------------------------------------------------

local Scope = {}
Scope.__index = Scope

local scopeUidCounter = 0

local function normalizeCreateOptions(opts, scope)
	local out = shallowClone(opts)

	-- Elements created through a scope bypass the engine's menu globalid
	-- input gate by default so agent/test UI stays clickable while the new
	-- main menu is open. Per-element/per-scope opt-out is supported.
	if (out.alwaysReceiveInput == nil) then
		if (out.receiveInputOverMenu ~= nil) then
			out.alwaysReceiveInput = out.receiveInputOverMenu
		elseif (scope and scope._alwaysReceiveInput) then
			out.alwaysReceiveInput = true
		end
	end
	out.receiveInputOverMenu = nil

	local pos = vec2(out.pos)
	if (not pos) then
		local px, py = tonumber(out.x), tonumber(out.y)
		if (px ~= nil or py ~= nil) then
			pos = { px or 0, py or 0 }
		end
	end
	if (not pos) then
		pos = vec2(out.shift)
	end
	out.pos = pos or { 0, 0 }
	if (out.shift ~= nil) then
		out.shift = vec2(out.shift) or out.pos
	end

	local w, h = providedSize(out)
	if (w == nil or h == nil) then
		local dw, dh = defaultSizeFor(out.parent)
		w = w or dw
		h = h or dh
	end
	out.size = { w, h }

	out.x, out.y, out.w, out.h, out.width, out.height = nil, nil, nil, nil, nil, nil

	if (out.parent == nil and out.globalid == nil) then
		out.globalid = scope.globalid
	end
	return out
end

function Scope:_ensureDraw()
	if (self._autoDraw == false or self._drawRegistered) then
		return false
	end
	if (self._hookKeys[hookKey("draw2d", self._drawHookName)]) then
		self._drawRegistered = true
		return false
	end
	self:addHook("draw2d", function()
		local ue = UE()
		if (ue and type(ue.drawVisuals) == "function") then
			ue.drawVisuals(self.globalid)
		end
	end, self._drawHookName)
	return true
end

function Scope:_ensureUnloadHook()
	if (self._autoCleanup == false) then
		return false
	end
	if (self._hookKeys[hookKey("unload", self._unloadHookName)]) then
		return false
	end
	self:addHook("unload", function()
		self:cleanup()
	end, self._unloadHookName)
	return true
end

function Scope:addHook(event, fn, name)
	if (type(event) ~= "string" or type(fn) ~= "function") then
		error("scope:addHook(event, fn [, name]) requires an event string and a function", 2)
	end
	local setName = name
	if (setName == nil) then
		self._hookCounter = (self._hookCounter or 0) + 1
		setName = "__uiScopeHook_" .. tostring(self.uid) .. "_" .. tostring(self._hookCounter)
	end
	setName = tostring(setName)
	local key = hookKey(event, setName)
	if (self._hookKeys[key]) then
		rawRemoveHook(event, setName)
		for i = #self._hooks, 1, -1 do
			if (hookKey(self._hooks[i].event, self._hooks[i].name) == key) then
				table.remove(self._hooks, i)
			end
		end
		self._hookKeys[key] = nil
		if (event == "draw2d" and setName == self._drawHookName) then
			self._drawRegistered = false
		end
	end
	rawAddHook(event, setName, fn)
	table.insert(self._hooks, { event = event, name = setName })
	self._hookKeys[key] = true
	if (event == "draw2d" and setName == self._drawHookName) then
		self._drawRegistered = true
	end
	return setName
end

Scope.hook = Scope.addHook

function Scope:removeHooks()
	local list = self._hooks
	self._hooks = {}
	self._hookKeys = {}
	self._drawRegistered = false
	for _, h in ipairs(list) do
		rawRemoveHook(h.event, h.name)
	end
	return #list
end

local function setTextfieldValue(elem, v)
	if (type(elem.textfieldstr) == "table") then
		elem.textfieldstr[1] = v
	else
		elem.textfieldstr = { v }
	end
	local lenFn = _G.utf8 and _G.utf8.safe_len
	if (type(lenFn) == "function") then
		local ok, n = pcall(lenFn, v)
		elem.textfieldindex = (ok and n) or #v
	else
		elem.textfieldindex = #v
	end
	elem.str = nil
	elem.text = v
end

-- When the loaded core predates the introspection/action APIs, attach
-- per-element fallbacks so elem:getText()/setText()/getValue() still work.
-- No-ops when the class provides the methods (the normal case).
local function attachFallbacks(elem, ue)
	local function missing(name)
		return not (ue and type(ue[name]) == "function")
	end
	if (missing("getText") and rawget(elem, "getText") == nil) then
		elem.getText = function(...)
			if (elem.textfield and type(elem.textfieldstr) == "table") then
				return elem.textfieldstr[1]
			end
			return elem.text
		end
	end
	if (missing("setText") and rawget(elem, "setText") == nil) then
		elem.setText = function(a, b)
			local txt = (a == elem) and b or a
			if (txt == nil) then
				txt = ""
			end
			txt = tostring(txt)
			if (elem.textfield) then
				setTextfieldValue(elem, txt)
			elseif (elem._uiAdapted) then
				applyAdaptedText(elem, txt, elem._uiAdapted)
			else
				elem.text = txt
			end
			return elem
		end
	end
	if (missing("getValue") and rawget(elem, "getValue") == nil) then
		elem.getValue = function(...)
			if (elem.textfield) then
				if (type(elem.textfieldstr) == "table") then
					return elem.textfieldstr[1]
				end
				return elem.text
			end
			if (elem.value ~= nil) then
				return elem.value
			end
			return elem.text
		end
	end
end

function Scope:create(options)
	if (type(options) ~= "table") then
		error("scope:create(options) requires an options table", 2)
	end
	if (self._cleaned) then
		self._cleaned = false
		self:_ensureUnloadHook()
	end
	local ue = UE()
	if (not ue or type(ue.new) ~= "function") then
		error("toriui.ui: UIElement core is not available (require \"toriui.uielement\" first)", 2)
	end
	local elem = ue.new(normalizeCreateOptions(options, self))
	if (type(elem) ~= "table") then
		error("toriui.ui: UIElement.new did not return an element", 2)
	end
	attachFallbacks(elem, ue)
	table.insert(self.elements, elem)
	if (elem.parent == nil) then
		table.insert(self._roots, elem)
		self:_ensureDraw()
	end
	return elem
end

Scope.element = Scope.create

function Scope:cleanup()
	if (self._cleaned) then
		return false
	end
	self._cleaned = true

	-- Kill roots first (killing a root kills its children), then any
	-- remaining tracked elements that are not already destroyed.
	local ordered, seen = {}, {}
	local function collect(list, rootsOnly)
		for _, e in ipairs(list or {}) do
			if (type(e) == "table" and not seen[e] and (not rootsOnly or e.parent == nil)) then
				seen[e] = true
				table.insert(ordered, e)
			end
		end
	end
	collect(self._roots, true)
	-- Pick up untracked roots sharing this globalid when the core can
	-- enumerate them (e.g. elements created via UIElement.new directly).
	local ue = UE()
	if (ue and type(ue.getAll) == "function") then
		local ok, all = pcall(function() return ue.getAll(self.globalid) end)
		if (ok and type(all) == "table") then
			collect(all, true)
		end
	end
	collect(self.elements, false)

	self._roots = {}
	self.elements = {}
	for _, e in ipairs(ordered) do
		if (not e.destroyed and type(e.kill) == "function") then
			pcall(function() e:kill() end)
		end
	end
	self:removeHooks()
	return true
end

Scope.destroy = Scope.cleanup

-- ---------------------------------------------------------------------------
-- Widgets
-- ---------------------------------------------------------------------------

local function widgetText(opts)
	local text = opts.text or opts.label or opts.caption or ""
	return tostring(text)
end

local function sizeWithDefaults(opts, defW, defH)
	local w, h = providedSize(opts)
	if (w == nil or h == nil) then
		return { w or defW, h or defH }
	end
	return nil
end

function Scope:panel(opts)
	if (type(opts) ~= "table") then
		opts = {}
	end
	local out = shallowClone(opts)
	applyDefaults(out, {
		bgColor = { 0.12, 0.12, 0.12, 0.95 },
		role = "panel"
	})
	local sz = sizeWithDefaults(opts, 200, 40)
	if (sz) then
		out.size = sz
	end
	stripKeys(out, "title", "caption", "onClick", "on_click")
	local elem = self:create(out)
	if (opts.title ~= nil) then
		elem.title = opts.title
	end
	if (opts.value ~= nil) then
		elem.value = opts.value
	end
	return elem
end

function Scope:label(opts)
	if (type(opts) == "string") then
		opts = { text = opts }
	end
	if (type(opts) ~= "table") then
		opts = {}
	end
	local text = widgetText(opts)
	local padX, padY = paddingFromOpts(opts, 4, 2)

	local out = shallowClone(opts)
	applyDefaults(out, {
		bgColor = { 1, 1, 1, 0 },
		role = "text"
	})
	local w, h = providedSize(opts)
	if (w == nil or h == nil) then
		local aw, ah = measureText(text, fontFrom(opts), scaleFrom(opts), padX, padY)
		out.size = { w or aw, h or ah }
	end
	stripKeys(out, "text", "caption", "onClick", "on_click", "onChange", "on_change")
	stripTextStyleKeys(out)
	local elem = self:create(out)

	local cfg = adaptedCfgFromOpts(opts, gconst("LEFTMID", 6), 4, 2)
	cfg.x, cfg.y = padX, padY
	applyAdaptedText(elem, text, cfg)
	if (opts.value ~= nil) then
		elem.value = opts.value
	end
	return elem
end

function Scope:button(opts)
	if (type(opts) == "string") then
		opts = { text = opts }
	end
	if (type(opts) ~= "table") then
		opts = {}
	end
	local text = widgetText(opts)
	local onClick = opts.onClick or opts.on_click
	local onDown = opts.onDown or opts.on_down
	local onHover = opts.onHover or opts.on_hover
	local onRightClick = opts.onRightClick or opts.on_rightClick or opts.on_right_click

	local out = shallowClone(opts)
	applyDefaults(out, {
		bgColor = { 0.25, 0.25, 0.25, 1 },
		hoverColor = { 0.35, 0.35, 0.35, 1 },
		pressedColor = { 0.18, 0.18, 0.18, 1 },
		shapeType = gconst("ROUNDED", 2),
		rounded = 4,
		interactive = true,
		role = "button"
	})
	local sz = sizeWithDefaults(opts, 200, 40)
	if (sz) then
		out.size = sz
	end
	stripKeys(out, "text", "caption",
		"onClick", "on_click", "onDown", "on_down", "onHover", "on_hover",
		"onRightClick", "on_rightClick", "on_right_click")
	stripTextStyleKeys(out)
	local elem = self:create(out)

	local cfg = adaptedCfgFromOpts(opts, gconst("CENTERMID", 7), 10, 4)
	applyAdaptedText(elem, text, cfg)

	local function facadeCb(cb)
		if (cb == nil) then
			return nil
		end
		return function(btn, x, y)
			return cb(elem, btn, x, y)
		end
	end
	assignHandlers(elem, {
		btnDown = chainHandler(opts.btnDown, facadeCb(onDown)),
		btnUp = chainHandler(opts.btnUp, facadeCb(onClick)),
		btnHover = hoverHandler(elem, opts.btnHover, onHover and function(e, x, y) return onHover(e, x, y) end),
		btnRightUp = chainHandler(opts.btnRightUp, facadeCb(onRightClick)),
		btnUpOutside = opts.btnUpOutside
	})
	if (opts.value ~= nil) then
		elem.value = opts.value
	end
	return elem
end

function Scope:textInput(opts)
	if (type(opts) == "string") then
		opts = { text = opts }
	end
	if (type(opts) ~= "table") then
		opts = {}
	end
	local initial = opts.value
	if (initial == nil) then
		initial = opts.text or ""
	end
	initial = tostring(initial)
	local placeholder = tostring(opts.placeholder or opts.defaultString or opts.hint or "")
	local onChange = opts.onChange or opts.on_change
	local onEnter = opts.onEnter or opts.on_enter
	local origEnter = opts.enteraction or opts.enterAction
	local origCustom = opts.textInputCustom
	local onClick = opts.onClick or opts.on_click
	local onDown = opts.onDown or opts.on_down
	local onHover = opts.onHover or opts.on_hover
	local onRightClick = opts.onRightClick or opts.on_rightClick or opts.on_right_click

	local font = fontFrom(opts)
	local align = alignFrom(opts, gconst("LEFTMID", 6))
	local scale = scaleFrom(opts)
	local padX, padY = paddingFromOpts(opts, 8, 4)
	local showCursor = not (opts.cursor == false or opts.noCursor == true)

	local out = shallowClone(opts)
	applyDefaults(out, {
		bgColor = { 0.08, 0.08, 0.08, 1 },
		hoverColor = { 0.16, 0.16, 0.16, 1 },
		pressedColor = { 0.2, 0.2, 0.2, 1 },
		shapeType = gconst("ROUNDED", 2),
		rounded = 4,
		interactive = true,
		role = "textbox",
		uiColor = colorFrom(opts) or { 1, 1, 1, 1 },
		uiShadowColor = shadowColorFrom(opts) or { 0, 0, 0, 0.6 }
	})
	out.textfield = true
	if (out.textfieldsingleline == nil) then
		out.textfieldsingleline = not (opts.multiline == true or opts.singleline == false)
	end
	out.textfieldstr = initial
	if (out.maxLength == nil and out.maxlength ~= nil) then
		out.maxLength = out.maxlength
	end
	out.maxlength = nil
	-- textfield elements are already inserted into UIKeyboardHandler by
	-- UIElement.new; also passing `keyboard = true` would duplicate them.
	out.keyboard = nil
	local sz = sizeWithDefaults(opts, 200, 40)
	if (sz) then
		out.size = sz
	end
	stripKeys(out, "value", "text", "caption", "placeholder", "defaultString", "hint",
		"onChange", "on_change", "onEnter", "on_enter", "enteraction", "enterAction",
		"textInputCustom", "cursor", "noCursor", "multiline", "singleline",
		"onClick", "on_click", "onDown", "on_down", "onHover", "on_hover",
		"onRightClick", "on_rightClick", "on_right_click")
	stripTextStyleKeys(out)
	local elem = self:create(out)

	elem.text = initial
	elem._lastTextValue = initial
	elem.textfieldcursorlen = showCursor and 7 or 1

	local textCfg = {
		font = font,
		align = align,
		maxscale = scale,
		minscale = opts.minscale or opts.minScale,
		intensity = opts.intensity,
		shadow = shadowFrom(opts),
		col1 = colorFrom(opts),
		col2 = shadowColorFrom(opts),
		baselineScale = opts.baselineScale or opts.baselineHeight,
		shadowIntensity = opts.shadowIntensity,
		padX = padX,
		padY = padY,
		placeholder = placeholder,
		showCursor = showCursor
	}
	elem._uiTextCfg = textCfg

	local function currentText()
		if (type(elem.textfieldstr) == "table" and elem.textfieldstr[1] ~= nil) then
			return tostring(elem.textfieldstr[1])
		end
		return tostring(elem.text or "")
	end

	-- Dynamic display: reads textfieldstr every frame and draws the text
	-- (plus a blinking cursor while focused, and the placeholder when
	-- empty) without needing adapted-text re-registration on each key.
	local function displayFn()
		if (elem.destroyed) then
			return
		end
		local raw = currentText()
		if (raw == "" and placeholder ~= "") then
			local pc
			if (textCfg.col1) then
				pc = { textCfg.col1[1] or 1, textCfg.col1[2] or 1, textCfg.col1[3] or 1,
					(textCfg.col1[4] or 1) * 0.5 }
			else
				pc = { 1, 1, 1, 0.5 }
			end
			elem:uiText(placeholder, padX, padY, font, align, scale, nil, textCfg.shadow,
				pc, textCfg.col2, textCfg.intensity, nil, textCfg.baselineScale, nil, false,
				textCfg.shadowIntensity)
		end
		local displayStr = raw
		if (showCursor and elem.keyboard) then
			local idx = tonumber(elem.textfieldindex) or #raw
			if (idx < 0) then
				idx = 0
			end
			local sub = (_G.utf8 and _G.utf8.sub) or string.sub
			local ok1, p1 = pcall(sub, raw, 0, idx)
			local ok2, p2 = pcall(sub, raw, idx + 1)
			if (ok1 and ok2) then
				local ue = UE()
				local clock = (ue and tonumber(ue.clock)) or 0
				local cursorColor = (math.floor(clock) % 2 == 0) and "^42" or "^00"
				displayStr = tostring(p1) .. cursorColor .. "|" .. "^00" .. tostring(p2)
			end
		end
		elem:uiText(displayStr, padX, padY, font, align, scale, nil, textCfg.shadow,
			textCfg.col1, textCfg.col2, textCfg.intensity, nil, textCfg.baselineScale, nil,
			true, textCfg.shadowIntensity)
	end

	if (type(elem.addCustomDisplay) == "function") then
		elem:addCustomDisplay(false, displayFn)
	elseif (type(elem.addAdaptedText) == "function") then
		elem:addAdaptedText(false, initial, padX, padY, font, align, scale, textCfg.minscale,
			textCfg.intensity, textCfg.shadow, textCfg.col1, textCfg.col2, true,
			textCfg.baselineScale)
	end

	local function facadeCb(cb)
		if (cb == nil) then
			return nil
		end
		return function(btn, x, y)
			return cb(elem, btn, x, y)
		end
	end

	-- Core calls textInputCustom() (no args) after textfieldKeyDown
	-- modifies the text and after handleInput processes characters.
	elem.textInputCustom = function()
		local v = currentText()
		if (v ~= elem._lastTextValue) then
			elem._lastTextValue = v
			elem.text = v
			if (onChange) then
				onChange(v, elem)
			end
		end
		if (origCustom) then
			origCustom(v, elem)
		end
	end

	if (onEnter or origEnter) then
		local enterFn = function(value)
			local v = tostring(value or currentText())
			elem._lastTextValue = v
			elem.text = v
			if (origEnter) then
				origEnter(v)
			end
			if (onEnter) then
				onEnter(v, elem)
			end
		end
		if (type(elem.addEnterAction) == "function") then
			elem:addEnterAction(enterFn)
		else
			elem.enteraction = enterFn
		end
	end

	-- Shadow setValue (when a class method exists, wrap it) so the facade's
	-- tracked last value and `elem.text` stay in sync. Programmatic sets do
	-- not fire onChange; typing does (via textInputCustom above).
	local ueAtCreate = UE()
	local classSetValue = ueAtCreate and ueAtCreate.setValue
	elem.setValue = function(a, b)
		local v = (a == elem) and b or a
		if (v == nil) then
			v = ""
		end
		v = tostring(v)
		if (type(classSetValue) == "function") then
			classSetValue(elem, v)
		else
			setTextfieldValue(elem, v)
		end
		elem.text = v
		elem._lastTextValue = v
		return v
	end

	if (not (ueAtCreate and ueAtCreate.getValue)) then
		elem.getValue = function(...) return currentText() end
	end
	if (not (ueAtCreate and ueAtCreate.getText)) then
		elem.getText = function(...) return currentText() end
	end

	-- Mouse down must enable the menu keyboard (core mouse handling alone
	-- only sets `keyboard = true`); chain any user handlers around it.
	local btnDownWrap = function(btn, x, y)
		if (type(elem.enableMenuKeyboard) == "function") then
			pcall(function() elem:enableMenuKeyboard() end)
		end
		local res
		if (opts.btnDown) then
			res = opts.btnDown(btn, x, y)
		end
		if (onDown) then
			local r = onDown(elem, btn, x, y)
			if (r ~= nil) then
				res = r
			end
		end
		return res
	end
	assignHandlers(elem, {
		btnDown = btnDownWrap,
		btnUp = chainHandler(opts.btnUp, facadeCb(onClick)),
		btnHover = hoverHandler(elem, opts.btnHover, onHover and function(e, x, y) return onHover(e, x, y) end),
		btnRightUp = chainHandler(opts.btnRightUp, facadeCb(onRightClick)),
		btnUpOutside = opts.btnUpOutside
	})

	local prevKill = elem.killAction
	elem.killAction = function()
		if (prevKill) then
			pcall(prevKill)
		end
		if (type(elem.disableMenuKeyboard) == "function") then
			pcall(function() elem:disableMenuKeyboard() end)
		end
	end

	return elem
end

Scope.textbox = Scope.textInput

local function toBool(v)
	return v == true or v == 1 or v == "true"
end

function Scope:toggle(opts)
	if (type(opts) == "string") then
		opts = { text = opts }
	end
	if (type(opts) ~= "table") then
		opts = {}
	end
	local labelText = tostring(opts.text or opts.labelText or opts.label or opts.caption or "")
	local initial = false
	if (opts.checked ~= nil) then
		initial = toBool(opts.checked)
	elseif (opts.value ~= nil) then
		initial = toBool(opts.value)
	elseif (opts.defaultChecked ~= nil) then
		initial = toBool(opts.defaultChecked)
	end
	local onChange = opts.onChange or opts.on_change
	local onClick = opts.onClick or opts.on_click
	local onDown = opts.onDown or opts.on_down
	local onHover = opts.onHover or opts.on_hover
	local onRightClick = opts.onRightClick or opts.on_rightClick or opts.on_right_click
	local checkedPrefix = opts.checkedPrefix or "[x] "
	local uncheckedPrefix = opts.uncheckedPrefix or "[ ] "

	local out = shallowClone(opts)
	applyDefaults(out, {
		bgColor = { 1, 1, 1, 0 },
		interactive = true,
		role = "checkbox"
	})
	local sz = sizeWithDefaults(opts, 200, 40)
	if (sz) then
		out.size = sz
	end
	stripKeys(out, "text", "labelText", "caption", "checked", "defaultChecked", "value",
		"checkedPrefix", "uncheckedPrefix",
		"onChange", "on_change", "onClick", "on_click", "onDown", "on_down",
		"onHover", "on_hover", "onRightClick", "on_rightClick", "on_right_click")
	stripTextStyleKeys(out)
	local elem = self:create(out)

	elem.value = initial
	elem.checked = initial
	elem._toggleLabel = labelText

	local cfg = adaptedCfgFromOpts(opts, gconst("LEFTMID", 6), 4, 2)
	local updating = false

	local function render()
		local disp = (elem.value and checkedPrefix or uncheckedPrefix) .. labelText
		if (updating) then
			elem.text = disp
			return
		end
		updating = true
		setElemText(elem, disp)
		updating = false
	end

	applyAdaptedText(elem, (initial and checkedPrefix or uncheckedPrefix) .. labelText, cfg)

	local function setToggle(v, fire)
		v = toBool(v)
		local changed = (elem.value ~= v)
		elem.value = v
		elem.checked = v
		if (changed) then
			render()
			if (fire and onChange) then
				onChange(v, elem)
			end
		end
		return elem.value
	end

	local function facadeCb(cb)
		if (cb == nil) then
			return nil
		end
		return function(btn, x, y)
			return cb(elem, btn, x, y)
		end
	end

	local clickWrap = function(btn, x, y)
		setToggle(not elem.value, true)
		local res
		if (opts.btnUp) then
			res = opts.btnUp(btn, x, y)
		end
		if (onClick) then
			local r = onClick(elem, btn, x, y)
			if (r ~= nil) then
				res = r
			end
		end
		return res
	end

	assignHandlers(elem, {
		btnDown = chainHandler(opts.btnDown, facadeCb(onDown)),
		btnUp = clickWrap,
		btnHover = hoverHandler(elem, opts.btnHover, onHover and function(e, x, y) return onHover(e, x, y) end),
		btnRightUp = chainHandler(opts.btnRightUp, facadeCb(onRightClick)),
		btnUpOutside = opts.btnUpOutside
	})

	-- Convenience mutators. `setChecked` fires onChange (when the value
	-- actually changes); the wrapped `setValue` below is quieter and only
	-- redraws. Note `elem.toggle` is deliberately left alone: the core
	-- uses that field name for its own toggle-input feature.
	elem.setChecked = function(a, b)
		local v = (a == elem) and b or a
		return setToggle(v, true)
	end
	elem.toggleChecked = function(...)
		return setToggle(not elem.value, true)
	end
	elem.flip = elem.toggleChecked

	local ueAtCreate = UE()
	local classSetValue = ueAtCreate and ueAtCreate.setValue
	elem.setValue = function(a, b)
		local v = (a == elem) and b or a
		if (v == nil) then
			v = elem.value
		end
		v = toBool(v)
		if (type(classSetValue) == "function") then
			classSetValue(elem, v)
		end
		elem.value = v
		elem.checked = v
		render()
		return elem.value
	end

	-- Keep the raw label in sync if user code calls elem:setText("...").
	elem.setText = function(a, b)
		local txt = (a == elem) and b or a
		if (txt == nil) then
			txt = ""
		end
		txt = tostring(txt)
		if (updating) then
			applyAdaptedText(elem, txt, cfg)
			return
		end
		local lbl = txt
		if (string.sub(lbl, 1, #checkedPrefix) == checkedPrefix) then
			lbl = string.sub(lbl, #checkedPrefix + 1)
		elseif (string.sub(lbl, 1, #uncheckedPrefix) == uncheckedPrefix) then
			lbl = string.sub(lbl, #uncheckedPrefix + 1)
		end
		labelText = lbl
		elem._toggleLabel = lbl
		render()
	end

	if (not (ueAtCreate and ueAtCreate.getValue)) then
		elem.getValue = function(...) return elem.value end
	end
	if (not (ueAtCreate and ueAtCreate.getText)) then
		elem.getText = function(...) return tostring(elem.text or "") end
	end

	return elem
end

Scope.checkbox = Scope.toggle

-- ---------------------------------------------------------------------------
-- Additional widgets: slider, dropdown, scrollable list
-- ---------------------------------------------------------------------------

local function clampValue(v, lo, hi)
	if (v < lo) then return lo end
	if (v > hi) then return hi end
	return v
end

local function snapValue(v, lo, hi, step)
	v = tonumber(v)
	if (v == nil) then
		v = lo
	end
	v = clampValue(v, lo, hi)
	if (step ~= nil and step > 0) then
		v = lo + math.floor((v - lo) / step + 0.5) * step
		v = clampValue(v, lo, hi)
		v = tonumber(string.format("%.6f", v)) or v
	end
	return v
end

local function normalizeChoiceItems(list)
	local out = {}
	if (type(list) ~= "table") then
		return out
	end
	for i, item in ipairs(list) do
		if (type(item) == "table") then
			local value = item.value
			if (value == nil) then
				value = item[1]
			end
			if (value == nil) then
				value = item.label or item.text or item.caption or item.name or i
			end
			local label = item.label
			if (label == nil) then label = item.text end
			if (label == nil) then label = item.caption end
			if (label == nil) then label = item.name end
			if (label == nil) then label = value end
			out[#out + 1] = {
				value = value,
				label = tostring(label),
				id = item.id,
				disabled = item.disabled == true,
			}
		else
			out[#out + 1] = { value = item, label = tostring(item) }
		end
	end
	return out
end

local function findChoiceIndex(choices, value)
	for i, item in ipairs(choices) do
		if (item.value == value) then
			return i
		end
	end
	return nil
end

function Scope:slider(opts)
	if (type(opts) ~= "table") then
		opts = {}
	end
	local lo = tonumber(opts.min or opts.minValue or opts.rangeMin) or 0
	local hi = tonumber(opts.max or opts.maxValue or opts.rangeMax) or 100
	if (hi < lo) then
		lo, hi = hi, lo
	end
	local step = tonumber(opts.step or opts.increment) or 0
	local initial = snapValue(opts.value or opts.initial or opts.default or lo, lo, hi, step)
	local onChange = opts.onChange or opts.on_change
	local onDrag = opts.onDrag or opts.on_drag
	local format = opts.format or opts.valueFormat
	local trackColor = opts.trackColor or opts.barColor or { 0.2, 0.2, 0.22, 1 }
	local fillColor = opts.fillColor or opts.progressColor or { 0.4, 0.65, 0.95, 1 }
	local thumbColor = opts.thumbColor or { 0.92, 0.92, 0.96, 1 }
	local showThumb = opts.thumb ~= false

	local out = shallowClone(opts)
	applyDefaults(out, {
		bgColor = trackColor,
		hoverColor = opts.hoverColor or trackColor,
		pressedColor = opts.pressedColor or trackColor,
		shapeType = gconst("ROUNDED", 2),
		rounded = tonumber(opts.rounded) or 6,
		interactive = true,
		role = "slider",
	})
	local sz = sizeWithDefaults(opts, 200, 24)
	if (sz) then
		out.size = sz
	end
	stripKeys(out, "min", "minValue", "rangeMin", "max", "maxValue", "rangeMax",
		"step", "increment", "value", "initial", "default", "onChange", "on_change",
		"onDrag", "on_drag", "trackColor", "barColor", "fillColor", "progressColor",
		"thumbColor", "thumb", "thumbWidth", "format", "valueFormat")
	stripTextStyleKeys(out)
	local elem = self:create(out)

	elem.min = lo
	elem.max = hi
	elem.step = step
	elem.value = initial
	elem._sliderTrackColor = trackColor
	elem._sliderFillColor = fillColor

	local fill = self:create({
		parent = elem,
		pos = { 0, 0 },
		size = { 1, elem.size.h },
		bgColor = fillColor,
		role = "sliderFill",
	})
	local thumb = nil
	if (showThumb) then
		thumb = self:create({
			parent = elem,
			pos = { 0, 0 },
			size = { 10, elem.size.h },
			bgColor = thumbColor,
			role = "sliderThumb",
		})
	end
	elem._sliderFill = fill
	elem._sliderThumb = thumb

	local function formatText()
		if (type(format) == "function") then
			local ok, res = pcall(format, elem.value, elem)
			if (ok and res ~= nil) then
				return tostring(res)
			end
		end
		return tostring(elem.value)
	end

	local function updateVisual()
		local w, h = elemSize(elem)
		local ratio = 0
		if (hi > lo) then
			ratio = ((tonumber(elem.value) or lo) - lo) / (hi - lo)
			ratio = clampValue(ratio, 0, 1)
		end
		local fillW = math.max(0, w * ratio)
		setElementSize(fill, fillW, h)
		moveElement(fill, 0, 0)
		if (thumb) then
			local tw = math.max(1, math.min(h, tonumber(opts.thumbWidth) or 12))
			local tx = clampValue(w * ratio - tw / 2, 0, math.max(0, w - tw))
			setElementSize(thumb, tw, h)
			moveElement(thumb, tx, 0)
		end
		elem.text = formatText()
	end

	local function applyValue(raw, fire, fromDrag)
		local nextValue = snapValue(raw, lo, hi, step)
		local changed = (nextValue ~= elem.value)
		elem.value = nextValue
		updateVisual()
		if (fire and changed and onChange) then
			onChange(nextValue, elem)
		end
		if (fire and fromDrag and onDrag) then
			onDrag(nextValue, elem)
		end
		return nextValue
	end

	local function valueFromX(x)
		local px = tonumber(elem.pos and elem.pos.x) or 0
		local w = tonumber(elem.size and elem.size.w) or 0
		if (w <= 0) then
			return elem.value
		end
		local ratio = clampValue(((tonumber(x) or px) - px) / w, 0, 1)
		return lo + ratio * (hi - lo)
	end

	local function dragAt(x)
		return applyValue(valueFromX(x), true, true)
	end

	assignHandlers(elem, {
		btnDown = function(btn, x, y)
			local res
			if (opts.btnDown) then res = opts.btnDown(btn, x, y) end
			if (btn == 1 or btn == nil) then
				dragAt(x)
			end
			return res
		end,
		btnHover = function(x, y)
			local res
			if (opts.btnHover) then res = opts.btnHover(x, y) end
			if (elem.hoverState == gconst("BTN_DN", 3)) then
				dragAt(x)
			end
			return res
		end,
		btnUp = function(btn, x, y)
			local res
			if (opts.btnUp) then res = opts.btnUp(btn, x, y) end
			if (btn == 1 or btn == nil) then
				applyValue(valueFromX(x), true, false)
			end
			return res
		end,
		btnRightUp = opts.btnRightUp,
		btnUpOutside = opts.btnUpOutside,
	})

	elem.setValue = function(a, b)
		local v = (a == elem) and b or a
		return applyValue(v, false, false)
	end
	elem.getValue = function()
		return elem.value
	end
	elem.getText = function()
		return formatText()
	end
	elem.increment = function(a, b)
		local delta = (a == elem) and b or a
		return applyValue(elem.value + (tonumber(delta) or step or 1), true, false)
	end
	elem.decrement = function(a, b)
		local delta = (a == elem) and b or a
		return applyValue(elem.value - (tonumber(delta) or step or 1), true, false)
	end
	elem.setRange = function(a, b, c, d)
		local newMin, newMax, newStep
		if (a == elem) then
			newMin, newMax, newStep = b, c, d
		else
			newMin, newMax, newStep = a, b, c
		end
		if (newMin ~= nil) then lo = tonumber(newMin) or lo end
		if (newMax ~= nil) then hi = tonumber(newMax) or hi end
		if (newStep ~= nil) then step = tonumber(newStep) or 0 end
		if (hi < lo) then lo, hi = hi, lo end
		elem.min, elem.max, elem.step = lo, hi, step
		applyValue(elem.value, false, false)
		return elem
	end
	elem.setSliderValue = function(a, b, fire)
		local v = (a == elem) and b or a
		local shouldFire = (a == elem) and fire or b
		return applyValue(v, shouldFire == true, false)
	end

	updateVisual()
	return elem
end

function Scope:dropdown(opts)
	if (type(opts) ~= "table") then
		opts = {}
	end
	local choices = normalizeChoiceItems(opts.options or opts.items or opts.choices)
	local onChange = opts.onChange or opts.on_change
	local placeholder = tostring(opts.placeholder or opts.prompt or "Select...")
	local arrow = opts.arrow
	local arrowText = ""
	if (arrow ~= false) then
		arrowText = (type(arrow) == "string" and arrow ~= "") and arrow or " v"
	end
	local rowH = tonumber(opts.rowHeight or opts.optionHeight) or 28
	local selectedIndex = nil
	local initialValue = nil
	if (opts.value ~= nil) then
		initialValue = opts.value
	elseif (opts.selectedValue ~= nil) then
		initialValue = opts.selectedValue
	end
	if (initialValue ~= nil) then
		selectedIndex = findChoiceIndex(choices, initialValue)
	end
	if (selectedIndex == nil) then
		local idx = opts.selectedIndex
		if (idx == nil and type(opts.selected) == "number" and opts.value == nil and opts.selectedValue == nil) then
			idx = opts.selected
		end
		if (idx == nil) then idx = opts.index or opts.defaultIndex end
		idx = tonumber(idx)
		if (idx ~= nil and choices[idx]) then
			selectedIndex = idx
			initialValue = choices[idx].value
		elseif (initialValue ~= nil) then
			initialValue = nil
		end
	end
	if (selectedIndex ~= nil) then
		initialValue = choices[selectedIndex].value
	end

	local function displayTextFor(index)
		if (index ~= nil and choices[index]) then
			return choices[index].label .. arrowText
		end
		return placeholder .. arrowText
	end

	local buttonOpts = shallowClone(opts)
	stripKeys(buttonOpts, "options", "items", "choices", "value", "selected", "selectedValue",
		"selectedIndex", "index", "defaultIndex", "placeholder", "prompt", "onChange", "on_change",
		"rowHeight", "optionHeight", "arrow", "listBgColor", "listBGColor", "optionColor",
		"optionHoverColor", "optionPressedColor", "optionTextColor", "maxVisible", "optionIdPrefix",
		"closeOnSelect", "title", "caption")
	buttonOpts.role = opts.role or "dropdown"
	buttonOpts.text = displayTextFor(selectedIndex)
	local userOnClick = opts.onClick or opts.on_click
	buttonOpts.onClick = function(elemArg, btn, x, y)
		-- Forward declaration: toggleList is installed below before any click.
		if (elemArg and elemArg.toggleList) then
			elemArg:toggleList()
		end
		if (userOnClick) then
			return userOnClick(elemArg, btn, x, y)
		end
	end
	if (buttonOpts.on_click ~= nil) then
		buttonOpts.on_click = nil
	end

	local elem = self:button(buttonOpts)
	elem.options = choices
	elem.value = initialValue
	elem.selectedIndex = selectedIndex

	local parent = elem.parent
	local listX, listY
	if (parent) then
		listX = tonumber(elem.shift and elem.shift.x) or 0
		listY = (tonumber(elem.shift and elem.shift.y) or 0) + (tonumber(elem.size and elem.size.h) or 0)
	else
		listX = tonumber(elem.pos and elem.pos.x) or 0
		listY = (tonumber(elem.pos and elem.pos.y) or 0) + (tonumber(elem.size and elem.size.h) or 0)
	end

	local listOpts = {
		parent = parent,
		id = opts.id and (tostring(opts.id) .. "__list") or nil,
		role = "dropdownList",
		pos = { listX, listY },
		size = { tonumber(elem.size and elem.size.w) or 200, math.max(1, #choices) * rowH },
		bgColor = opts.listBgColor or opts.listBGColor or { 0.1, 0.1, 0.12, 1 },
		shapeType = gconst("SQUARE", 1),
	}
	local list = self:create(listOpts)
	elem._dropdownList = list

	local rows = {}
	local prefix = opts.optionIdPrefix
	if (prefix == nil) then
		prefix = opts.id and (tostring(opts.id) .. "_opt_") or ("dropdown_" .. tostring(elem.uid) .. "_opt_")
	end
	local itemColor = opts.optionColor or { 0.16, 0.16, 0.18, 1 }
	local itemHover = opts.optionHoverColor or { 0.28, 0.28, 0.32, 1 }
	for i, item in ipairs(choices) do
		local rowId = item.id or (prefix .. tostring(i))
		local row = self:button({
			parent = list,
			id = rowId,
			role = "dropdownOption",
			text = item.label,
			x = 0,
			y = (i - 1) * rowH,
			width = tonumber(elem.size and elem.size.w) or 200,
			height = rowH,
			paddingX = 8,
			paddingY = 4,
			font = opts.font,
			align = gconst("LEFTMID", 6),
			bgColor = itemColor,
			hoverColor = itemHover,
			pressedColor = opts.optionPressedColor or itemColor,
			onClick = function()
				if (item.disabled) then
					return
				end
				if (elem.selectIndex) then
					elem:selectIndex(i, true)
				end
			end,
		})
		rows[i] = row
	end
	elem._dropdownRows = rows
	list:hide()

	local function renderLabel()
		local text = displayTextFor(elem.selectedIndex)
		elem._dropdownLabel = text
		elem.text = text
		setElemText(elem, text)
	end

	local function openList()
		if (list.destroyed) then return false end
		if (not list.displayed) then
			list:show()
		end
		return true
	end

	local function closeList()
		if (list.destroyed) then return false end
		if (list.displayed) then
			list:hide()
		end
		return true
	end

	local function toggleList()
		if (list.displayed) then
			return closeList()
		end
		return openList()
	end

	local function selectIndex(idx, fire)
		idx = tonumber(idx)
		if (idx == nil or not choices[idx]) then
			return false
		end
		local item = choices[idx]
		if (item.disabled) then
			return false
		end
		local changed = (elem.selectedIndex ~= idx)
		elem.selectedIndex = idx
		elem.value = item.value
		renderLabel()
		closeList()
		if (changed and fire and onChange) then
			onChange(item.value, elem)
		end
		return item.value
	end

	local function setValueByValue(value, fire)
		local idx = findChoiceIndex(choices, value)
		if (idx == nil) then
			if (value == nil) then
				local changed = (elem.selectedIndex ~= nil)
				elem.selectedIndex = nil
				elem.value = nil
				renderLabel()
				closeList()
				if (changed and fire and onChange) then
					onChange(nil, elem)
				end
				return nil
			end
			return nil
		end
		return selectIndex(idx, fire)
	end

	elem.openList = openList
	elem.closeList = closeList
	elem.toggleList = toggleList
	elem.isOpen = function() return list.displayed == true end
	elem.selectIndex = function(a, b, c)
		local idx = (a == elem) and b or a
		local fire = (a == elem) and c or b
		return selectIndex(idx, fire == true)
	end
	elem.setSelectedIndex = function(a, b, c)
		local idx = (a == elem) and b or a
		local fire = (a == elem) and c or b
		return selectIndex(idx, fire == true)
	end
	elem.setValue = function(a, b, c)
		local value, fire
		if (a == elem) then
			value, fire = b, c
		else
			value, fire = a, b
		end
		return setValueByValue(value, fire == true)
	end
	elem.getValue = function()
		return elem.value
	end
	elem.getText = function()
		return elem._dropdownLabel or displayTextFor(elem.selectedIndex)
	end
	elem.getSelectedIndex = function()
		return elem.selectedIndex
	end
	elem.getSelectedItem = function()
		if (elem.selectedIndex) then
			return choices[elem.selectedIndex]
		end
		return nil
	end

	local prevKill = elem.killAction
	elem.killAction = function()
		if (prevKill) then
			pcall(prevKill)
		end
		if (list and not list.destroyed) then
			pcall(function() list:kill() end)
		end
	end

	elem._dropdownLabel = displayTextFor(selectedIndex)
	return elem
end

Scope.select = Scope.dropdown

function Scope:list(opts)
	if (type(opts) ~= "table") then
		opts = {}
	end
	local items = normalizeChoiceItems(opts.items or opts.options or opts.choices)
	local onChange = opts.onChange or opts.on_change
	local onSelect = opts.onSelect or opts.on_select
	local onScroll = opts.onScroll or opts.on_scroll
	local rowH = tonumber(opts.rowHeight or opts.itemHeight) or 28
	local pad = tonumber(opts.padding) or 0
	local itemColor = opts.itemColor or { 0.16, 0.16, 0.18, 1 }
	local itemHover = opts.itemHoverColor or { 0.26, 0.26, 0.3, 1 }
	local selectedColor = opts.selectedColor or opts.selectColor or { 0.3, 0.45, 0.7, 1 }

	local out = shallowClone(opts)
	applyDefaults(out, {
		bgColor = opts.bgColor or { 0.08, 0.08, 0.1, 1 },
		shapeType = gconst("ROUNDED", 2),
		rounded = tonumber(opts.rounded) or 4,
		interactive = true,
		scrollEnabled = true,
		role = "list",
	})
	local sz = sizeWithDefaults(opts, 240, 160)
	if (sz) then
		out.size = sz
	end
	stripKeys(out, "items", "options", "choices", "rowHeight", "itemHeight", "rowIdPrefix",
		"itemIdPrefix", "onChange", "on_change", "onSelect", "on_select", "onScroll", "on_scroll",
		"selectedColor", "selectColor", "itemColor", "itemHoverColor", "value",
		"selectedValue", "selectedIndex", "index", "defaultIndex")
	stripTextStyleKeys(out)
	local elem = self:create(out)

	elem.items = items
	elem.rows = {}
	elem.rowHeight = rowH
	elem.scrollOffset = 0
	elem.selectedIndex = nil
	elem.value = nil

	local initialIndex = nil
	if (opts.selectedIndex ~= nil or opts.index ~= nil or opts.defaultIndex ~= nil) then
		initialIndex = tonumber(opts.selectedIndex or opts.index or opts.defaultIndex)
	end
	local initialValue = opts.value
	if (initialValue == nil) then initialValue = opts.selectedValue end
	if (initialIndex == nil and initialValue ~= nil) then
		initialIndex = findChoiceIndex(items, initialValue)
	end
	if (initialIndex ~= nil and items[initialIndex]) then
		elem.selectedIndex = initialIndex
		elem.value = items[initialIndex].value
		initialValue = items[initialIndex].value
	else
		initialValue = nil
	end

	local prefix = opts.rowIdPrefix or opts.itemIdPrefix
	if (prefix == nil) then
		prefix = opts.id and (tostring(opts.id) .. "_row_") or ("list_" .. tostring(elem.uid) .. "_row_")
	end
	local rowWidth = math.max(1, (tonumber(elem.size and elem.size.w) or 240) - pad * 2)
	for i, item in ipairs(items) do
		local rowId = item.id or (prefix .. tostring(i))
		local row = self:button({
			parent = elem,
			id = rowId,
			role = "listItem",
			text = item.label,
			x = pad,
			y = pad + (i - 1) * rowH,
			width = rowWidth,
			height = rowH,
			paddingX = 8,
			paddingY = 4,
			font = opts.font,
			align = gconst("LEFTMID", 6),
			bgColor = (i == elem.selectedIndex) and selectedColor or itemColor,
			hoverColor = itemHover,
			pressedColor = itemHover,
			onClick = function()
				if (item.disabled) then
					return
				end
				if (elem.selectIndex) then
					elem:selectIndex(i, true)
				end
			end,
		})
		elem.rows[i] = row
	end

	local function updateVisibility()
		local w, h = elemSize(elem)
		local visibleCount = math.max(1, math.floor((h - pad * 2) / rowH))
		local maxScroll = math.max(0, #items - visibleCount)
		elem.scrollOffset = clampValue(math.floor(tonumber(elem.scrollOffset) or 0), 0, maxScroll)
		for i, row in ipairs(elem.rows) do
			local relY = pad + (i - 1 - elem.scrollOffset) * rowH
			moveElement(row, pad, relY)
			local inside = (relY >= 0 and relY + rowH <= h + 0.001)
			if (inside) then
				if (not row.displayed) then
					row:show()
				end
			elseif (row.displayed) then
				row:hide()
			end
		end
		return maxScroll
	end

	local function updateSelectionVisuals()
		for i, row in ipairs(elem.rows) do
			row.bgColor = (i == elem.selectedIndex) and selectedColor or itemColor
		end
	end

	local function selectIndex(idx, fire)
		idx = tonumber(idx)
		if (idx == nil or not items[idx]) then
			return false
		end
		local item = items[idx]
		if (item.disabled) then
			return false
		end
		local changed = (elem.selectedIndex ~= idx)
		elem.selectedIndex = idx
		elem.value = item.value
		elem.text = item.label
		updateSelectionVisuals()
		if (changed and fire) then
			if (onSelect) then
				onSelect(item.value, idx, elem)
			end
			if (onChange) then
				onChange(item.value, elem)
			end
		end
		return item.value
	end

	local function setValueByValue(value, fire)
		local idx = findChoiceIndex(items, value)
		if (idx == nil) then
			if (value == nil) then
				local changed = (elem.selectedIndex ~= nil)
				elem.selectedIndex = nil
				elem.value = nil
				elem.text = ""
				updateSelectionVisuals()
				if (changed and fire) then
					if (onSelect) then onSelect(nil, nil, elem) end
					if (onChange) then onChange(nil, elem) end
				end
				return nil
			end
			return nil
		end
		return selectIndex(idx, fire)
	end

	local function setScroll(offset, fire)
		local old = elem.scrollOffset
		local maxScroll = updateVisibility()
		elem.scrollOffset = clampValue(math.floor(tonumber(offset) or 0), 0, maxScroll)
		updateVisibility()
		if (fire and elem.scrollOffset ~= old and onScroll) then
			onScroll(elem.scrollOffset, elem)
		end
		return elem.scrollOffset
	end

	local function scrollBy(delta, fire)
		return setScroll((tonumber(elem.scrollOffset) or 0) + (tonumber(delta) or 0), fire)
	end

	-- Root receives wheel-scroll events when enabled; ignore clicks that are
	-- outside its bounds or not scroll wheel input.
	elem.btnDown = function(btn, x, y)
		if (btn ~= 4 and btn ~= 5) then
			return false
		end
		local px = tonumber(elem.pos and elem.pos.x) or 0
		local py = tonumber(elem.pos and elem.pos.y) or 0
		local w = tonumber(elem.size and elem.size.w) or 0
		local h = tonumber(elem.size and elem.size.h) or 0
		if (x > px and x < px + w and y > py and y < py + h) then
			scrollBy(btn == 4 and -1 or 1, true)
			return true
		end
		return false
	end

	elem.setValue = function(a, b, c)
		local value, fire
		if (a == elem) then
			value, fire = b, c
		else
			value, fire = a, b
		end
		return setValueByValue(value, fire == true)
	end
	elem.getValue = function()
		return elem.value
	end
	elem.getText = function()
		if (elem.selectedIndex and items[elem.selectedIndex]) then
			return items[elem.selectedIndex].label
		end
		return ""
	end
	elem.getSelectedIndex = function()
		return elem.selectedIndex
	end
	elem.getSelectedItem = function()
		if (elem.selectedIndex) then
			return items[elem.selectedIndex]
		end
		return nil
	end
	elem.selectIndex = function(a, b, c)
		local idx = (a == elem) and b or a
		local fire = (a == elem) and c or b
		return selectIndex(idx, fire == true)
	end
	elem.setSelectedIndex = elem.selectIndex
	elem.scrollBy = function(a, b, c)
		local delta = (a == elem) and b or a
		local fire = (a == elem) and c or b
		return scrollBy(delta, fire == true)
	end
	elem.setScroll = function(a, b, c)
		local offset = (a == elem) and b or a
		local fire = (a == elem) and c or b
		return setScroll(offset, fire == true)
	end
	elem.getScroll = function()
		return elem.scrollOffset
	end
	elem.getMaxScroll = function()
		local _, h = elemSize(elem)
		local visibleCount = math.max(1, math.floor((h - pad * 2) / rowH))
		return math.max(0, #items - visibleCount)
	end
	elem.scrollToItem = function(a, b)
		local idx = (a == elem) and b or a
		idx = tonumber(idx)
		if (idx == nil) then return elem.scrollOffset end
		local _, h = elemSize(elem)
		local visibleCount = math.max(1, math.floor((h - pad * 2) / rowH))
		local offset = elem.scrollOffset
		if (idx - 1 < offset) then
			offset = idx - 1
		elseif (idx > offset + visibleCount) then
			offset = idx - visibleCount
		end
		return setScroll(offset, true)
	end

	-- Keep the current selection's row visible when initially scrolled out.
	local initIdx = elem.selectedIndex
	updateVisibility()
	if (initIdx ~= nil) then
		elem:scrollToItem(initIdx)
	end

	local prevKill = elem.killAction
	elem.killAction = function()
		if (prevKill) then
			pcall(prevKill)
		end
	end

	return elem
end

Scope.scrollList = Scope.list
Scope.listView = Scope.list

local function viewportSize()
	local w = tonumber(_G.WIN_W) or 0
	local h = tonumber(_G.WIN_H) or 0
	if (w <= 0 or h <= 0) and type(_G.get_window_size) == "function" then
		local ok, gw, gh = pcall(_G.get_window_size)
		if (ok) then
			w = tonumber(gw) or w
			h = tonumber(gh) or h
		end
	end
	if (w <= 0) then w = 1280 end
	if (h <= 0) then h = 720 end
	return w, h
end

local function safeAreaRect()
	local vw, vh = viewportSize()
	local area = { x = 0, y = 0, w = vw, h = vh }
	if (type(_G.get_window_safe_size) == "function") then
		local ok, sx, sy, sw, sh = pcall(_G.get_window_safe_size)
		sx, sy, sw, sh = tonumber(sx), tonumber(sy), tonumber(sw), tonumber(sh)
		if (ok and sx and sy and sw and sh and sw > 0 and sh > 0) then
			area.x, area.y, area.w, area.h = sx, sy, sw, sh
		end
	end
	return area
end

function Scope:modal(opts)
	if (type(opts) ~= "table") then
		opts = {}
	end
	local vw, vh = viewportSize()
	local dialogW = tonumber(opts.w or opts.width) or 360
	local dialogH = tonumber(opts.h or opts.height) or 200
	local dialogX = tonumber(opts.x)
	local dialogY = tonumber(opts.y)
	if (dialogX == nil) then dialogX = (vw - dialogW) / 2 end
	if (dialogY == nil) then dialogY = (vh - dialogH) / 2 end
	local bg = opts.bgColor or { 0.14, 0.14, 0.16, 0.98 }
	local padX = tonumber(opts.paddingX) or 16
	local padY = tonumber(opts.paddingY) or 12

	local backdrop = self:create({
		id = opts.backdropId or (opts.id and (tostring(opts.id) .. "__backdrop") or nil),
		role = "modalBackdrop",
		pos = { 0, 0 },
		size = { vw, vh },
		bgColor = opts.backdropColor or { 0, 0, 0, 0.55 },
		shapeType = gconst("SQUARE", 1),
		interactive = true,
	})

	local dialog = self:panel({
		id = opts.id,
		role = opts.role or "modal",
		x = dialogX,
		y = dialogY,
		width = dialogW,
		height = dialogH,
		bgColor = bg,
		hoverColor = bg,
		pressedColor = bg,
		shapeType = gconst("ROUNDED", 2),
		rounded = tonumber(opts.rounded) or 6,
		interactive = true,
	})

	local titleLabel = nil
	if (opts.title ~= nil and opts.title ~= false) then
		titleLabel = self:label({
			parent = dialog,
			id = opts.titleId or (opts.id and (tostring(opts.id) .. "__title") or nil),
			text = tostring(opts.title),
			x = padX,
			y = padY,
			width = math.max(1, dialogW - padX * 2),
			height = tonumber(opts.titleHeight) or 28,
			font = opts.titleFont or opts.font or defaultFont(),
			align = alignFrom(opts, gconst("LEFTMID", 6)),
			color = opts.titleColor or colorFrom(opts),
			shadowColor = opts.titleShadowColor or shadowColorFrom(opts),
		})
	end
	local messageLabel = nil
	if (opts.message ~= nil or opts.text ~= nil) then
		local msgY = titleLabel and (padY + 32) or padY
		messageLabel = self:label({
			parent = dialog,
			id = opts.messageId or (opts.id and (tostring(opts.id) .. "__message") or nil),
			text = tostring(opts.message or opts.text or ""),
			x = padX,
			y = msgY,
			width = math.max(1, dialogW - padX * 2),
			height = math.max(24, dialogH - msgY - 56),
			font = opts.font or defaultFont(),
			align = alignFrom(opts, gconst("LEFT", 0)),
			color = opts.color or colorFrom(opts),
			shadowColor = opts.shadowColor or shadowColorFrom(opts),
		})
	end

	-- Swallow input on the dialog body (children added later are checked first).
	assignHandlers(dialog, {
		btnDown = function() return true end,
		btnUp = function() return true end,
		btnHover = function() end,
		btnRightUp = function() return true end,
		btnUpOutside = function() end,
	})
	assignHandlers(backdrop, {
		btnDown = function() return true end,
		btnUp = function(btn, x, y)
			if (type(opts.onBackdrop) == "function") then
				pcall(opts.onBackdrop, dialog, btn, x, y)
			end
			if (opts.closeOnBackdrop or opts.dismissOnBackdrop) and dialog.close then
				dialog:close()
			end
			return true
		end,
		btnHover = function() end,
		btnRightUp = function() return true end,
		btnUpOutside = function() end,
	})

	local openState = true
	dialog.backdrop = backdrop
	dialog.titleLabel = titleLabel
	dialog.messageLabel = messageLabel

	local function setOpen(state)
		state = state == true
		if (state == openState) then
			return openState
		end
		openState = state
		if (state) then
			backdrop:show()
			dialog:show()
		else
			dialog:hide()
			backdrop:hide()
		end
		return openState
	end

	dialog.open = function()
		return setOpen(true)
	end
	dialog.close = function()
		local was = openState
		setOpen(false)
		if (was and type(opts.onClose) == "function") then
			pcall(opts.onClose, dialog)
		end
		return dialog
	end
	dialog.isOpen = function()
		return openState == true
	end
	dialog.cleanup = function()
		setOpen(false)
		if (not dialog.destroyed) then
			pcall(function() dialog:kill() end)
		end
		if (backdrop and not backdrop.destroyed) then
			pcall(function() backdrop:kill() end)
		end
		return true
	end
	dialog.setMessage = function(a, b)
		local text = (a == dialog) and b or a
		if (dialog.messageLabel and not dialog.messageLabel.destroyed) then
			setElemText(dialog.messageLabel, tostring(text or ""))
		end
		return dialog
	end
	dialog.setTitle = function(a, b)
		local text = (a == dialog) and b or a
		if (dialog.titleLabel and not dialog.titleLabel.destroyed) then
			setElemText(dialog.titleLabel, tostring(text or ""))
		end
		return dialog
	end

	if (opts.open == false) then
		openState = false
		dialog:hide()
		backdrop:hide()
	end
	return dialog
end

function Scope:confirm(opts)
	if (type(opts) ~= "table") then
		opts = {}
	end
	local dialogW = tonumber(opts.w or opts.width) or 360
	local dialogH = tonumber(opts.h or opts.height) or 190
	local modalOpts = shallowClone(opts)
	modalOpts.w = dialogW
	modalOpts.h = dialogH
	modalOpts.role = opts.role or "confirm"
	if (modalOpts.title == nil and opts.title ~= false) then
		modalOpts.title = "Confirm"
	end
	if (modalOpts.message == nil) then
		modalOpts.message = opts.text or opts.body or ""
	end
	local dialog = self:modal(modalOpts)

	local btnW = tonumber(opts.buttonWidth) or 96
	local btnH = tonumber(opts.buttonHeight) or 34
	local pad = tonumber(opts.paddingX) or 16
	local gap = tonumber(opts.buttonGap) or 8
	local btnY = dialogH - pad - btnH
	local onConfirm = opts.onConfirm or opts.on_confirm
	local onCancel = opts.onCancel or opts.on_cancel
	local closeOnAction = opts.closeOnAction ~= false

	local function doConfirm()
		local keepOpen = false
		if (type(onConfirm) == "function") then
			local ok, res = pcall(onConfirm, dialog)
			if (ok and res == false) then
				keepOpen = true
			end
		end
		if (not keepOpen and closeOnAction) then
			dialog:close()
		end
		return not keepOpen
	end

	local function doCancel()
		local keepOpen = false
		if (type(onCancel) == "function") then
			local ok, res = pcall(onCancel, dialog)
			if (ok and res == false) then
				keepOpen = true
			end
		end
		if (not keepOpen and closeOnAction) then
			dialog:close()
		end
		return not keepOpen
	end

	local showCancel = opts.showCancel ~= false
	local confirmX = dialogW - pad - btnW
	if (showCancel) then
		confirmX = confirmX - btnW - gap
	end
	local confirmBtn = self:button({
		parent = dialog,
		id = opts.confirmId or (opts.id and (tostring(opts.id) .. "__confirm") or nil),
		role = "confirmButton",
		text = tostring(opts.confirmText or opts.okText or "OK"),
		x = confirmX,
		y = btnY,
		width = btnW,
		height = btnH,
		onClick = function()
			doConfirm()
		end,
	})
	local cancelBtn = nil
	if (showCancel) then
		cancelBtn = self:button({
			parent = dialog,
			id = opts.cancelId or (opts.id and (tostring(opts.id) .. "__cancel") or nil),
			role = "cancelButton",
			text = tostring(opts.cancelText or "Cancel"),
			x = confirmX + btnW + gap,
			y = btnY,
			width = btnW,
			height = btnH,
			onClick = function()
				doCancel()
			end,
		})
	end
	dialog.confirmButton = confirmBtn
	dialog.cancelButton = cancelBtn
	dialog.confirm = doConfirm
	dialog.cancel = doCancel
	return dialog
end

function Scope:tooltip(opts)
	if (type(opts) == "string") then
		opts = { text = opts }
	elseif (type(opts) ~= "table") then
		opts = {}
	end
	local text = tostring(opts.text or opts.label or opts.tip or "")
	local target = opts.target
	if (type(target) == "string") then
		local ue = UE()
		if (ue and type(ue.find) == "function") then
			target = ue.find(target)
		end
	end
	local padX, padY = paddingFromOpts(opts, 8, 4)
	local font = fontFrom(opts)
	local scale = scaleFrom(opts)
	local w = tonumber(opts.w or opts.width)
	local h = tonumber(opts.h or opts.height)
	if (w == nil or h == nil) then
		local aw, ah = measureText(text, font, scale, padX, padY)
		w = w or aw
		h = h or ah
	end
	local out = shallowClone(opts)
	stripKeys(out, "text", "label", "tip", "target", "gap", "offsetX", "offsetY",
		"placement", "padding", "paddingX", "paddingY", "padX", "padY", "autoHide", "labelId")
	stripTextStyleKeys(out)
	applyDefaults(out, {
		bgColor = opts.bgColor or { 0.08, 0.08, 0.1, 0.95 },
		shapeType = gconst("ROUNDED", 2),
		rounded = tonumber(opts.rounded) or 4,
		role = "tooltip",
	})
	out.size = { w, h }

	local gap = tonumber(opts.gap) or 6
	local tipX, tipY = tonumber(opts.x), tonumber(opts.y)
	local tip = self:create(out)

	local label = self:label({
		parent = tip,
		id = opts.labelId or (opts.id and (tostring(opts.id) .. "__label") or nil),
		text = text,
		x = padX,
		y = padY,
		width = math.max(1, w - padX * 2),
		height = math.max(1, h - padY * 2),
		font = font,
		align = alignFrom(opts, gconst("CENTERMID", 7)),
		scale = scale,
		color = colorFrom(opts),
		shadowColor = shadowColorFrom(opts),
	})
	tip.label = label
	tip.text = text

	local function position()
		local vw, vh = viewportSize()
		local px = tipX
		local py = tipY
		if (target and not target.destroyed) then
			local tx = tonumber(target.pos and target.pos.x) or 0
			local ty = tonumber(target.pos and target.pos.y) or 0
			local tw = tonumber(target.size and target.size.w) or 0
			local th = tonumber(target.size and target.size.h) or 0
			local mw, mh = elemSize(tip)
			px = tx + (tw - mw) / 2
			py = ty + th + gap
			if (py + mh > vh) then
				py = ty - mh - gap
			end
			if (px < 0) then px = 0 end
			if (px + mw > vw) then px = math.max(0, vw - mw) end
			if (py < 0) then py = 0 end
		end
		if (px == nil) then px = 0 end
		if (py == nil) then py = 0 end
		moveElementAbsolute(tip, px, py)
		tip._tooltipX = px
		tip._tooltipY = py
	end

	local visible = false
	local function showTip()
		if (tip.destroyed) then return false end
		position()
		visible = true
		tip:show()
		return true
	end
	local function hideTip()
		if (tip.destroyed) then return false end
		visible = false
		tip:hide()
		return true
	end

	tip.showTooltip = showTip
	tip.hideTooltip = hideTip
	tip.showTip = showTip
	tip.hideTip = hideTip
	tip.isTooltipVisible = function() return visible end
	tip.setText = function(a, b)
		local value = (a == tip) and b or a
		value = tostring(value or "")
		tip.text = value
		if (tip.label and not tip.label.destroyed) then
			setElemText(tip.label, value)
		end
		return tip
	end
	tip.setTooltipText = tip.setText
	tip.getText = function()
		return tip.text or text
	end

	-- Position then hide initially.
	position()
	tip:hide()

	if (target) then
		self:addHook("pre_draw", function()
			if (tip.destroyed) then return end
			local hovered = false
			if (not target.destroyed) then
				local none = gconst("BTN_NONE", 0)
				if (target.hoverState ~= nil and target.hoverState ~= none) then
					hovered = true
				elseif (target.keyboard or target.textfield) then
					-- Show when a focused text field / keyboard target is active.
					for _, k in ipairs(_G.UIKeyboardHandler or {}) do
						if (k == target and k.keyboard == true) then
							hovered = true
							break
						end
					end
				end
			end
			if (hovered) then
				if (not visible) then showTip() else position() end
			elseif (visible) then
				hideTip()
			end
		end)
	end

	return tip
end

function Scope:window(opts)
	if (type(opts) ~= "table") then
		opts = {}
	end
	local vw, vh = viewportSize()
	local w = tonumber(opts.w or opts.width) or 320
	local h = tonumber(opts.h or opts.height) or 220
	local x = tonumber(opts.x)
	local y = tonumber(opts.y)
	if (x == nil) then x = (vw - w) / 2 end
	if (y == nil) then y = (vh - h) / 2 end
	local bg = opts.bgColor or { 0.14, 0.14, 0.16, 0.98 }
	local draggable = opts.draggable ~= false
	local headerH = tonumber(opts.headerHeight or opts.titleHeight) or 30
	local onMove = opts.onMove or opts.on_move or opts.onDrag or opts.on_drag
	local onClose = opts.onClose or opts.on_close

	local panelOpts = shallowClone(opts)
	stripKeys(panelOpts, "header", "headerHeight", "titleHeight", "draggable", "onMove", "on_move",
		"onDrag", "on_drag", "clamp", "clampToScreen", "showClose", "closeText", "onClose",
		"on_close", "titleId", "closeId", "closeOnAction", "paddingX", "paddingY",
		"titleFont", "titleColor", "titleShadowColor")
	panelOpts.role = opts.role or "window"
	panelOpts.x = x
	panelOpts.y = y
	panelOpts.width = w
	panelOpts.height = h
	panelOpts.bgColor = bg
	panelOpts.hoverColor = opts.hoverColor or bg
	panelOpts.pressedColor = opts.pressedColor or bg
	panelOpts.shapeType = opts.shapeType or gconst("ROUNDED", 2)
	panelOpts.rounded = opts.rounded or 6
	panelOpts.interactive = true

	local win = self:panel(panelOpts)
	local titleBar = (opts.title ~= false) and (opts.title or opts.header) or nil
	local titleLabel = nil
	local closeBtn = nil
	if (titleBar ~= nil) then
		win.title = tostring(titleBar)
		titleLabel = self:label({
			parent = win,
			id = opts.titleId or (opts.id and (tostring(opts.id) .. "__title") or nil),
			text = tostring(titleBar),
			x = 10,
			y = math.max(4, (headerH - 22) / 2),
			width = math.max(20, w - (opts.showClose and (headerH + 10) or 16)),
			height = 22,
			font = opts.titleFont or opts.font or defaultFont(),
			align = alignFrom(opts, gconst("LEFTMID", 6)),
			color = opts.titleColor or colorFrom(opts),
			shadowColor = opts.titleShadowColor or shadowColorFrom(opts),
		})
		win.titleLabel = titleLabel
	end
	if (opts.showClose) then
		closeBtn = self:button({
			parent = win,
			id = opts.closeId or (opts.id and (tostring(opts.id) .. "__close") or nil),
			role = "windowCloseButton",
			text = tostring(opts.closeText or "X"),
			x = math.max(0, w - headerH + 4),
			y = 4,
			width = math.max(16, headerH - 8),
			height = math.max(16, headerH - 8),
			onClick = function()
				if (opts.closeOnAction == false) then
					if (type(onClose) == "function") then
						pcall(onClose, win)
					end
				elseif (win.close) then
					win:close()
				end
			end,
		})
		win.closeButton = closeBtn
	end

	local dragging = false
	local dragOffsetX, dragOffsetY = 0, 0
	local userDown = opts.btnDown
	local userHover = opts.btnHover
	local userUp = opts.btnUp
	local userUpOutside = opts.btnUpOutside
	local userRightUp = opts.btnRightUp

	local function absPos()
		return tonumber(win.pos and win.pos.x) or 0, tonumber(win.pos and win.pos.y) or 0
	end

	local function dragTo(x, y)
		local nx = x + dragOffsetX
		local ny = y + dragOffsetY
		if (opts.clamp ~= false and opts.clampToScreen ~= false) then
			local vw2, vh2 = viewportSize()
			local ww, wh = elemSize(win)
			if (ww <= vw2) then nx = clampValue(nx, 0, vw2 - ww) else nx = clampValue(nx, vw2 - ww, 0) end
			if (wh <= vh2) then ny = clampValue(ny, 0, vh2 - wh) else ny = clampValue(ny, vh2 - wh, 0) end
		end
		moveElementAbsolute(win, nx, ny)
		win.pos.x, win.pos.y = nx, ny
		if (type(onMove) == "function") then
			onMove(nx, ny, win)
		end
	end

	assignHandlers(win, {
		btnDown = function(btn, x2, y2)
			local res
			if (userDown) then res = userDown(btn, x2, y2) end
			if (draggable and (btn == 1 or btn == nil)) then
				local px, py = absPos()
				dragging = true
				dragOffsetX = px - (tonumber(x2) or px)
				dragOffsetY = py - (tonumber(y2) or py)
			end
			return res
		end,
		btnHover = function(x2, y2)
			local res
			if (userHover) then res = userHover(x2, y2) end
			if (dragging and win.hoverState == gconst("BTN_DN", 3)) then
				dragTo(tonumber(x2) or 0, tonumber(y2) or 0)
			end
			return res
		end,
		btnUp = function(btn, x2, y2)
			dragging = false
			if (userUp) then return userUp(btn, x2, y2) end
		end,
		btnUpOutside = function(btn, x2, y2)
			dragging = false
			if (userUpOutside) then return userUpOutside(btn, x2, y2) end
		end,
		btnRightUp = userRightUp,
	})

	win.setTitle = function(a, b)
		local value = (a == win) and b or a
		value = tostring(value or "")
		win.title = value
		if (win.titleLabel and not win.titleLabel.destroyed) then
			setElemText(win.titleLabel, value)
		end
		return win
	end
	win.close = function()
		if (win.destroyed) then return win end
		dragging = false
		if (win.displayed ~= false) then
			win:hide()
			if (type(onClose) == "function") then
				pcall(onClose, win)
			end
		end
		return win
	end
	win.open = function()
		if (win.destroyed) then return win end
		if (not win.displayed) then
			win:show()
		end
		return win
	end
	win.isOpen = function()
		return win.displayed ~= false
	end
	win.cleanup = function()
		if (not win.destroyed) then
			pcall(function() win:kill() end)
		end
		return true
	end

	return win
end

-- ---------------------------------------------------------------------------
-- Layout helpers
-- ---------------------------------------------------------------------------

local function windowSize()
	local w = tonumber(_G.WIN_W) or 0
	local h = tonumber(_G.WIN_H) or 0
	if ((w <= 0 or h <= 0) and type(_G.get_window_size) == "function") then
		local ok, gw, gh = pcall(_G.get_window_size)
		if (ok) then
			w, h = tonumber(gw) or w, tonumber(gh) or h
		end
	end
	return w, h
end

function UI.centerElement(elem, opts)
	if (type(elem) ~= "table") then
		error("UI.centerElement(elem [, opts]) requires an element", 2)
	end
	opts = opts or {}
	local w, h = elemSize(elem)

	local ax, ay, aw, ah = 0, 0, windowSize()
	local area = opts.area
	if (type(opts.parent) == "table" and opts.parent.size) then
		area = opts.parent
	end
	if (type(area) == "table" and area.size and area.pos) then
		local aw2, ah2 = elemSize(area)
		ax, ay, aw, ah = tonumber(area.pos.x) or 0, tonumber(area.pos.y) or 0, aw2, ah2
	elseif (type(area) == "table") then
		ax = tonumber(area[1] or area.x) or 0
		ay = tonumber(area[2] or area.y) or 0
		aw = tonumber(area[3] or area.w or area.width) or aw
		ah = tonumber(area[4] or area.h or area.height) or ah
	elseif (opts.w ~= nil or opts.h ~= nil or opts.width ~= nil or opts.height ~= nil) then
		ax = tonumber(opts.x) or 0
		ay = tonumber(opts.y) or 0
		aw = tonumber(opts.w or opts.width) or aw
		ah = tonumber(opts.h or opts.height) or ah
	end

	local function currentPos()
		if (elem.parent) then
			local s = elem.shift or {}
			return tonumber(s.x or s[1]) or 0, tonumber(s.y or s[2]) or 0
		end
		local p = elem.pos or {}
		return tonumber(p.x or p[1]) or 0, tonumber(p.y or p[2]) or 0
	end
	local curX, curY = currentPos()

	local targetX, targetY = curX, curY
	if (opts.horizontal ~= false) then
		local absX = ax + (aw - w) / 2
		targetX = elem.parent and (absX - (tonumber(elem.parent.pos and elem.parent.pos.x) or 0)) or absX
	end
	if (opts.vertical ~= false) then
		local absY = ay + (ah - h) / 2
		targetY = elem.parent and (absY - (tonumber(elem.parent.pos and elem.parent.pos.y) or 0)) or absY
	end

	moveElement(elem, targetX, targetY)
	return elem
end

local function maxOf(values, fallback)
	local m = fallback
	for _, v in ipairs(values) do
		if (type(v) == "number" and v > m) then
			m = v
		end
	end
	return m
end

function UI.layoutColumn(elements, opts)
	if (type(elements) ~= "table") then
		error("UI.layoutColumn(elements [, opts]) requires an array of elements", 2)
	end
	opts = opts or {}
	local gap = tonumber(opts.gap or opts.spacing) or 8
	local padding = tonumber(opts.padding) or 0
	local startX = tonumber(opts.x) or 0
	local y = (tonumber(opts.y) or 0) + padding
	local align = string.lower(tostring(opts.align or "left"))

	local refW = tonumber(opts.w or opts.width)
	if (refW == nil and elements[1] and elements[1].parent) then
		refW = elemSize(elements[1].parent)
	end
	if (refW == nil) then
		local widths = {}
		for i, e in ipairs(elements) do
			widths[i] = (elemSize(e))
		end
		refW = maxOf(widths, 0)
	end

	for _, elem in ipairs(elements) do
		local w, h = elemSize(elem)
		local x = startX + padding
		if (align == "center" or align == "centre") then
			x = startX + (refW - w) / 2
		elseif (align == "right") then
			x = startX + refW - w - padding
		end
		moveElement(elem, x, y)
		y = y + h + gap
	end
	return elements
end

function UI.layoutRow(elements, opts)
	if (type(elements) ~= "table") then
		error("UI.layoutRow(elements [, opts]) requires an array of elements", 2)
	end
	opts = opts or {}
	local gap = tonumber(opts.gap or opts.spacing) or 8
	local padding = tonumber(opts.padding) or 0
	local startY = tonumber(opts.y) or 0
	local x = (tonumber(opts.x) or 0) + padding

	local valign = string.lower(tostring(opts.valign or opts.align or "top"))
	if (valign ~= "top" and valign ~= "middle" and valign ~= "center" and valign ~= "centre" and valign ~= "bottom") then
		valign = "top"
	end
	local refH = tonumber(opts.h or opts.height)
	if (refH == nil and elements[1] and elements[1].parent) then
		local _, ph = elemSize(elements[1].parent)
		refH = ph
	end
	if (refH == nil) then
		local heights = {}
		for i, e in ipairs(elements) do
			local _, eh = elemSize(e)
			heights[i] = eh
		end
		refH = maxOf(heights, 0)
	end

	for _, elem in ipairs(elements) do
		local w, h = elemSize(elem)
		local y = startY + padding
		if (valign == "middle" or valign == "center" or valign == "centre") then
			y = startY + (refH - h) / 2
		elseif (valign == "bottom") then
			y = startY + refH - h - padding
		end
		moveElement(elem, x, y)
		x = x + w + gap
	end
	return elements
end

function UI.safeArea()
	return safeAreaRect()
end

function UI.layoutStack(elements, opts)
	if (type(elements) ~= "table") then
		error("UI.layoutStack(elements [, opts]) requires an array of elements", 2)
	end
	opts = opts or {}
	local padding = tonumber(opts.padding) or 0
	local startX = tonumber(opts.x) or 0
	local startY = tonumber(opts.y) or 0
	local refW = tonumber(opts.w or opts.width)
	local refH = tonumber(opts.h or opts.height)
	if (elements[1] and elements[1].parent) then
		local pw, ph = elemSize(elements[1].parent)
		refW = refW or pw
		refH = refH or ph
	end
	if (refW == nil or refH == nil) then
		local ws, hs = {}, {}
		for i, e in ipairs(elements) do
			ws[i], hs[i] = elemSize(e)
		end
		refW = refW or maxOf(ws, 0)
		refH = refH or maxOf(hs, 0)
	end
	local halign = string.lower(tostring(opts.align or opts.halign or "center"))
	local valign = string.lower(tostring(opts.valign or "center"))
	for _, elem in ipairs(elements) do
		local w, h = elemSize(elem)
		local x = startX + padding
		if (halign == "center" or halign == "centre" or halign == "middle") then
			x = startX + (refW - w) / 2
		elseif (halign == "right") then
			x = startX + refW - w - padding
		end
		local y = startY + padding
		if (valign == "middle" or valign == "center" or valign == "centre") then
			y = startY + (refH - h) / 2
		elseif (valign == "bottom") then
			y = startY + refH - h - padding
		end
		moveElement(elem, x, y)
	end
	return elements
end

function UI.layoutWrap(elements, opts)
	if (type(elements) ~= "table") then
		error("UI.layoutWrap(elements [, opts]) requires an array of elements", 2)
	end
	opts = opts or {}
	local gapX = tonumber(opts.gap or opts.gapX or opts.spacing) or 8
	local gapY = tonumber(opts.rowGap or opts.gapY or opts.lineGap) or gapX
	local padding = tonumber(opts.padding) or 0
	local startX = tonumber(opts.x) or 0
	local startY = tonumber(opts.y) or 0
	local width = tonumber(opts.w or opts.width)
	if (width == nil and elements[1] and elements[1].parent) then
		width = elemSize(elements[1].parent)
	end
	if (width == nil) then
		local vw = viewportSize()
		width = vw - startX
	end
	local innerW = math.max(1, width - padding * 2)
	local rows = {}
	local row = {}
	local cursorX = 0
	local rowH = 0
	for _, elem in ipairs(elements) do
		local w, h = elemSize(elem)
		if (#row > 0 and cursorX + w > innerW + 0.001) then
			rows[#rows + 1] = { items = row, height = rowH, width = cursorX - gapX }
			row = {}
			cursorX = 0
			rowH = 0
		end
		row[#row + 1] = elem
		cursorX = cursorX + w + gapX
		if (h > rowH) then rowH = h end
	end
	if (#row > 0) then
		rows[#rows + 1] = { items = row, height = rowH, width = cursorX - gapX }
	end
	local align = string.lower(tostring(opts.align or opts.halign or "left"))
	local y = startY + padding
	for _, r in ipairs(rows) do
		local offset = 0
		if (align == "center" or align == "centre") then
			offset = math.max(0, (innerW - r.width) / 2)
		elseif (align == "right") then
			offset = math.max(0, innerW - r.width)
		end
		local x = startX + padding + offset
		for _, elem in ipairs(r.items) do
			local w = elemSize(elem)
			moveElement(elem, x, y)
			x = x + w + gapX
		end
		y = y + r.height + gapY
	end
	return elements
end

function UI.layoutGrid(elements, opts)
	if (type(elements) ~= "table") then
		error("UI.layoutGrid(elements [, opts]) requires an array of elements", 2)
	end
	opts = opts or {}
	local cols = math.max(1, math.floor(tonumber(opts.columns or opts.cols) or 2))
	local gapX = tonumber(opts.gapX or opts.gap or opts.spacing) or 8
	local gapY = tonumber(opts.gapY or opts.gap or opts.spacing) or gapX
	local padding = tonumber(opts.padding) or 0
	local startX = tonumber(opts.x) or 0
	local startY = tonumber(opts.y) or 0
	local maxW, maxH = 0, 0
	for _, elem in ipairs(elements) do
		local w, h = elemSize(elem)
		if (w > maxW) then maxW = w end
		if (h > maxH) then maxH = h end
	end
	local cellW = tonumber(opts.cellW or opts.cellWidth)
	local cellH = tonumber(opts.cellH or opts.cellHeight)
	if (cellW == nil and (opts.w ~= nil or opts.width ~= nil)) then
		local totalW = tonumber(opts.w or opts.width) or 0
		cellW = math.max(0, (totalW - padding * 2 - gapX * (cols - 1)) / cols)
	end
	cellW = cellW or maxW
	if (cellH == nil and (opts.h ~= nil or opts.height ~= nil)) then
		local totalH = tonumber(opts.h or opts.height) or 0
		local rows = math.max(1, math.ceil(#elements / cols))
		cellH = math.max(0, (totalH - padding * 2 - gapY * (rows - 1)) / rows)
	end
	cellH = cellH or maxH
	local halign = string.lower(tostring(opts.align or opts.halign or "left"))
	local valign = string.lower(tostring(opts.valign or "top"))
	local stretch = opts.stretch == true
	for i, elem in ipairs(elements) do
		local w, h = elemSize(elem)
		if (stretch) then
			setElementSize(elem, cellW, cellH)
			w, h = cellW, cellH
		end
		local col = (i - 1) % cols
		local row = math.floor((i - 1) / cols)
		local cellX = startX + padding + col * (cellW + gapX)
		local cellY = startY + padding + row * (cellH + gapY)
		local x = cellX
		local y = cellY
		if (halign == "center" or halign == "centre") then
			x = cellX + (cellW - w) / 2
		elseif (halign == "right") then
			x = cellX + cellW - w
		end
		if (valign == "middle" or valign == "center" or valign == "centre") then
			y = cellY + (cellH - h) / 2
		elseif (valign == "bottom") then
			y = cellY + cellH - h
		end
		moveElement(elem, x, y)
	end
	return elements
end

function UI.autoSize(elem, opts)
	if (type(elem) ~= "table") then
		error("UI.autoSize(elem [, opts]) requires an element", 2)
	end
	opts = opts or {}
	if (type(elem.updatePos) == "function") then
		pcall(function() elem:updatePos() end)
	end
	local ex = tonumber(elem.pos and elem.pos.x) or 0
	local ey = tonumber(elem.pos and elem.pos.y) or 0
	local maxR, maxB = 0, 0
	for _, child in ipairs(elem.child or {}) do
		if (type(child) == "table" and not child.destroyed) then
			local cx = (tonumber(child.pos and child.pos.x) or (ex + (tonumber(child.shift and child.shift.x) or 0))) - ex
			local cy = (tonumber(child.pos and child.pos.y) or (ey + (tonumber(child.shift and child.shift.y) or 0))) - ey
			local cw, ch = elemSize(child)
			if (cx + cw > maxR) then maxR = cx + cw end
			if (cy + ch > maxB) then maxB = cy + ch end
		end
	end
	local padX, padY = paddingFromOpts(opts, 0, 0)
	local w = maxR + padX
	local h = maxB + padY
	local fixedW = tonumber(opts.width or opts.w)
	local fixedH = tonumber(opts.height or opts.h)
	if (opts.targetWidth or opts.targetHeight) then
		fixedW = fixedW or tonumber(opts.targetWidth)
		fixedH = fixedH or tonumber(opts.targetHeight)
	end
	if (fixedW ~= nil) then w = fixedW end
	if (fixedH ~= nil) then h = fixedH end
	w = math.max(w, tonumber(opts.minW or opts.minWidth) or 0)
	h = math.max(h, tonumber(opts.minH or opts.minHeight) or 0)
	if (opts.maxW or opts.maxWidth) then w = math.min(w, tonumber(opts.maxW or opts.maxWidth)) end
	if (opts.maxH or opts.maxHeight) then h = math.min(h, tonumber(opts.maxH or opts.maxHeight)) end
	setElementSize(elem, w, h)
	if (type(elem.updatePos) == "function") then
		pcall(function() elem:updatePos() end)
	end
	return elem
end

function UI.anchorElement(elem, spec, area)
	if (type(elem) ~= "table") then
		error("UI.anchorElement(elem, spec [, area]) requires an element", 2)
	end
	spec = spec or {}
	local ax, ay, aw, ah
	if (type(area) == "table" and area.size and area.pos) then
		ax = tonumber(area.pos.x) or 0
		ay = tonumber(area.pos.y) or 0
		aw, ah = elemSize(area)
	elseif (type(area) == "table") then
		ax = tonumber(area.x or area[1] or 0) or 0
		ay = tonumber(area.y or area[2] or 0) or 0
		aw = tonumber(area.w or area.width or area[3] or 0) or 0
		ah = tonumber(area.h or area.height or area[4] or 0) or 0
	elseif (elem.parent) then
		ax = tonumber(elem.parent.pos and elem.parent.pos.x) or 0
		ay = tonumber(elem.parent.pos and elem.parent.pos.y) or 0
		aw, ah = elemSize(elem.parent)
	else
		local sa = safeAreaRect()
		ax, ay, aw, ah = sa.x, sa.y, sa.w, sa.h
	end
	local w, h = elemSize(elem)
	local newW = tonumber(spec.width or spec.w) or w
	local newH = tonumber(spec.height or spec.h) or h
	local left, right, top, bottom = spec.left, spec.right, spec.top, spec.bottom
	local function has(v) return v ~= nil and v ~= false end
	local function offset(v)
		if (v == true) then return 0 end
		return tonumber(v) or 0
	end
	if (has(left) and has(right) and spec.width == nil and spec.w == nil) then
		newW = math.max(0, aw - offset(left) - offset(right))
	end
	if (has(top) and has(bottom) and spec.height == nil and spec.h == nil) then
		newH = math.max(0, ah - offset(top) - offset(bottom))
	end
	local curX = tonumber(elem.pos and elem.pos.x) or ax
	local curY = tonumber(elem.pos and elem.pos.y) or ay
	local x, y
	if (has(left)) then
		x = ax + offset(left)
	elseif (has(right)) then
		x = ax + aw - newW - offset(right)
	elseif (spec.centerX ~= nil or spec.centerHorizontal) then
		x = ax + (aw - newW) / 2 + (tonumber(spec.centerX) or 0)
	elseif (spec.x ~= nil) then
		x = ax + (tonumber(spec.x) or 0)
	else
		x = curX
	end
	if (has(top)) then
		y = ay + offset(top)
	elseif (has(bottom)) then
		y = ay + ah - newH - offset(bottom)
	elseif (spec.centerY ~= nil or spec.centerVertical) then
		y = ay + (ah - newH) / 2 + (tonumber(spec.centerY) or 0)
	elseif (spec.y ~= nil) then
		y = ay + (tonumber(spec.y) or 0)
	else
		y = curY
	end
	x = x + (tonumber(spec.offsetX) or 0)
	y = y + (tonumber(spec.offsetY) or 0)
	if (newW ~= w or newH ~= h) then
		setElementSize(elem, newW, newH)
	end
	moveElementAbsolute(elem, x, y)
	if (type(elem.updatePos) == "function") then
		pcall(function() elem:updatePos() end)
	end
	return elem
end

function Scope:center(elem, opts)
	return UI.centerElement(elem, opts)
end

function Scope:layoutColumn(elements, opts)
	return UI.layoutColumn(elements, opts)
end

function Scope:layoutRow(elements, opts)
	return UI.layoutRow(elements, opts)
end

function Scope:layoutStack(elements, opts)
	return UI.layoutStack(elements, opts)
end

function Scope:layoutWrap(elements, opts)
	return UI.layoutWrap(elements, opts)
end

function Scope:layoutGrid(elements, opts)
	return UI.layoutGrid(elements, opts)
end

function Scope:autoSize(elem, opts)
	return UI.autoSize(elem, opts)
end

function Scope:anchor(elem, spec, area)
	UI.anchorElement(elem, spec, area)
	self:addHook("resolution_changed", function()
		if (not elem.destroyed) then
			UI.anchorElement(elem, spec, area)
		end
	end)
	return elem
end

function Scope:safeArea()
	return UI.safeArea()
end

-- ---------------------------------------------------------------------------
-- Scope factory
-- ---------------------------------------------------------------------------

---Creates a UI scope managing its own globalid, draw hook and lifetime.
---@param name string|table Scope name (or an options table with `name`)
---@param opts table? `{ globalid?, autoDraw = true, autoCleanup = true, receiveInputOverMenu = true }`
---@return table scope
function UI.scope(name, opts)
	if (type(name) == "table") then
		opts = name
		name = opts.name
	end
	opts = opts or {}
	scopeUidCounter = scopeUidCounter + 1
	local uid = scopeUidCounter

	local scopeName = tostring(name or opts.name or ("scope" .. uid))
	local globalid = tonumber(opts.globalid) or UI.allocateGlobalId()
	local hookNamePart = string.gsub(scopeName, "[^%w_%-]", "_")
	local alwaysReceiveInput = true
	if (opts.receiveInputOverMenu == false or opts.alwaysReceiveInput == false) then
		alwaysReceiveInput = false
	end

	local scope = {
		name = scopeName,
		globalid = globalid,
		uid = uid,
		elements = {},
		_roots = {},
		_hooks = {},
		_hookKeys = {},
		_hookCounter = 0,
		_autoDraw = opts.autoDraw ~= false,
		_autoCleanup = not (opts.autoCleanup == false or opts.cleanupOnUnload == false),
		_alwaysReceiveInput = alwaysReceiveInput,
		_drawRegistered = false,
		_cleaned = false,
		_drawHookName = "__uiScopeDraw_" .. tostring(uid),
		_unloadHookName = "__uiScope_" .. hookNamePart .. "_" .. tostring(uid)
	}
	setmetatable(scope, { __index = Scope })

	scope:_ensureUnloadHook()
	return scope
end

UI.newScope = UI.scope
UI.UIElement = UE()

return UI
