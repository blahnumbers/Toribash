--
-- toriui/agent.lua
--
-- Agent automation bridge for Toribash (enabled with --agent).
--
-- Protocol: one JSON object per line on stdin/stdout.
--   Request:  {"id": <any, optional>, "cmd": "<command>", "params": {...}}
--             ("method" is accepted as an alias for "cmd")
--   Response: {"id": <same id or null>, "ok": true,  "result": <value>}
--          or {"id": ..., "ok": false, "error": {"message": "...", "code": "..."}}
--
-- The C++ side (see TBLuaWrapper in src/lua_wrapper.cpp) owns the stdin reader
-- thread and exposes agent_next_line()/agent_respond(); this module is pumped
-- once per main-loop iteration through the global tb_agent_poll().

if (_G.tb_agent_poll ~= nil) then
	return
end

local ok_json, json_module = pcall(require, "toriui.json")
local JSON = (ok_json and json_module) or _G.JSON
if (JSON == nil) then
	error("toriui.agent: toriui.json is not available")
end

local MAX_LINES_PER_POLL = 16
local MAX_DEPTH = 8
local MAX_STRING = 8192

local state = {
	frame = 0,
	lastScript = nil,
	pending = {}, -- { {id=..., target=...}, ... } for frame.wait
	clockOverride = nil,
}

local DEFERRED = {}

local function fail(message)
	error(tostring(message), 0)
end

-- Convert an arbitrary Lua value into something JSON.encode can handle:
-- functions/userdata become nil (omitted), cycles/depth cut off, NaN/inf
-- become strings, sparse/mixed tables are normalised.
local function sanitize(value, depth, seen)
	depth = depth or 0
	seen = seen or {}
	local value_type = type(value)
	if (value_type == "nil" or value_type == "boolean") then
		return value
	elseif (value_type == "number") then
		if (value ~= value or value == math.huge or value == -math.huge) then
			return tostring(value)
		end
		return value
	elseif (value_type == "string") then
		if (#value > MAX_STRING) then
			return value:sub(1, MAX_STRING) .. "...[truncated]"
		end
		return value
	elseif (value_type == "table") then
		if (depth >= MAX_DEPTH) then
			return "<max-depth>"
		end
		if (seen[value]) then
			return "<cycle>"
		end
		seen[value] = true
		-- Decide array vs object: an array has only contiguous integer keys from 1
		local is_array = true
		local count = 0
		for k in pairs(value) do
			count = count + 1
			if (type(k) ~= "number" or k < 1 or math.floor(k) ~= k) then
				is_array = false
				break
			end
		end
		if (is_array and count ~= #value) then
			is_array = false
		end
		local result = {}
		if (is_array) then
			for i, v in ipairs(value) do
				result[i] = sanitize(v, depth + 1, seen)
			end
		else
			for k, v in pairs(value) do
				local sanitized = sanitize(v, depth + 1, seen)
				if (sanitized ~= nil) then
					if (type(k) == "string" or type(k) == "number" or type(k) == "boolean") then
						result[tostring(k)] = sanitized
					end
				end
			end
		end
		seen[value] = nil
		return result
	else
		-- function, userdata, thread, ...
		return nil
	end
end

local function respond(id, ok, payload, code)
	local response = { id = sanitize(id), ok = ok }
	if (ok) then
		response.result = sanitize(payload)
	else
		local message = tostring(payload)
		if (#message > 2000) then
			message = message:sub(1, 2000) .. "...[truncated]"
		end
		response.error = {
			message = message,
			code = code or "error",
		}
	end
	local line = nil
	local ok_encode, encoded = pcall(function() return JSON.encode(response) end)
	if (ok_encode and type(encoded) == "string") then
		line = encoded
	else
		-- Last-resort fallback: a hand-built minimal JSON error line
		local message = tostring(payload or "internal agent error")
		message = message:gsub("\\", "\\\\"):gsub("\"", "\\\""):gsub("%c", " ")
		line = "{\"id\":null,\"ok\":false,\"error\":{\"message\":\"" .. message .. "\",\"code\":\"encode_error\"}}"
	end
	if (_G.agent_respond ~= nil) then
		pcall(_G.agent_respond, line)
	end
end

local function respond_ok(id, result)
	respond(id, true, result)
end

local function respond_error(id, message, code)
	respond(id, false, message, code)
end

local function call_protected(fn)
	if (debug ~= nil and debug.traceback ~= nil) then
		return xpcall(fn, function(err)
			return debug.traceback(tostring(err), 2)
		end)
	end
	return pcall(fn)
end

local function require_params(params)
	if (params == nil) then
		return {}
	end
	if (type(params) ~= "table") then
		fail("params must be an object")
	end
	return params
end

local function require_string(params, name)
	local value = params[name]
	if (type(value) ~= "string" or value == "") then
		fail("missing or invalid string parameter: " .. name)
	end
	return value
end

local function require_number(params, name)
	local value = params[name]
	if (type(value) ~= "number") then
		fail("missing or invalid number parameter: " .. name)
	end
	return value
end

local function clock_now()
	local ok, value = pcall(function()
		if (os.clock_real ~= nil) then
			return os.clock_real()
		end
		return get_clock_real()
	end)
	if (ok and type(value) == "number") then
		return value
	end
	return 0
end

local function set_clock_override(seconds)
	state.clockOverride = seconds
	if (_G.set_lua_clock_override ~= nil) then
		set_lua_clock_override(seconds)
	end
end

local function clear_clock_override()
	state.clockOverride = nil
	if (_G.clear_lua_clock_override ~= nil) then
		clear_lua_clock_override()
	end
end

-------------------------------------------------------------------------------
-- UIElement helpers (the uielement.lua automation API is used when present;
-- every call is guarded so a missing function yields an error, not a crash).
-------------------------------------------------------------------------------

local function get_ui_element_class()
	local elem_class = _G.UIElement
	if (type(elem_class) ~= "table") then
		return nil
	end
	return elem_class
end

local function elem_id_of(elem)
	if (type(elem) ~= "table") then
		return nil
	end
	if (elem.id ~= nil) then
		return elem.id
	end
	if (type(elem.options) == "table" and elem.options.id ~= nil) then
		return elem.options.id
	end
	return nil
end

local function find_fallback(id, seen)
	seen = seen or {}
	local roots = _G.UIElementManager
	if (type(roots) ~= "table") then
		return nil
	end
	local function walk(elem, depth)
		if (type(elem) ~= "table" or depth > 32 or seen[elem]) then
			return nil
		end
		seen[elem] = true
		if (elem_id_of(elem) == id) then
			return elem
		end
		for _, field in ipairs({ "child", "children", "childElements", "elements" }) do
			local children = elem[field]
			if (type(children) == "table") then
				for _, child in ipairs(children) do
					local found = walk(child, depth + 1)
					if (found ~= nil) then
						return found
					end
				end
			end
		end
		return nil
	end
	for _, root in ipairs(roots) do
		local found = walk(root, 0)
		if (found ~= nil) then
			return found
		end
	end
	return nil
end

local function resolve_element(id)
	local elem_class = get_ui_element_class()
	if (elem_class ~= nil and type(elem_class.find) == "function") then
		local ok, elem = pcall(elem_class.find, id)
		if (ok and elem ~= nil) then
			return elem
		end
	end
	return find_fallback(id)
end

-- Try the element's own instance method first (widgets in toriui/ui.lua
-- override getText/getValue/setValue/setText), then fall back to the
-- element-class APIs: UIElement.<name>(id, ...), UIElement.<name>(elem, ...).
local function call_element_op(op_name, id, ...)
	local nargs = select("#", ...)
	local args = { ... }
	local elem_class = get_ui_element_class()
	local resolved = resolve_element(id)
	if (resolved ~= nil) then
		local own = rawget(resolved, op_name)
		if (type(own) == "function") then
			local ok, result = pcall(function() return own(resolved, unpack(args, 1, nargs)) end)
			if (ok) then
				return result
			end
		end
	end
	if (elem_class ~= nil and type(elem_class[op_name]) == "function") then
		local ok, result = pcall(function() return elem_class[op_name](id, unpack(args, 1, nargs)) end)
		if (ok) then
			return result
		end
		if (resolved ~= nil) then
			local ok2, result2 = pcall(function() return elem_class[op_name](resolved, unpack(args, 1, nargs)) end)
			if (ok2) then
				return result2
			end
		end
	end
	if (resolved == nil) then
		fail("UIElement not found: " .. tostring(id))
	end
	if (type(resolved[op_name]) == "function") then
		local ok, result = pcall(function() return resolved[op_name](resolved, unpack(args, 1, nargs)) end)
		if (ok) then
			return result
		end
		fail("UIElement." .. op_name .. " failed for id: " .. tostring(id))
	end
	fail("UIElement." .. op_name .. " is not available (element id: " .. tostring(id) .. ")")
end

local function element_state(id)
	local elem = resolve_element(id)
	if (elem == nil) then
		fail("UIElement not found: " .. tostring(id))
	end
	local elem_class = get_ui_element_class()
	if (elem_class ~= nil and type(elem_class.getState) == "function") then
		local ok, elem_state = pcall(elem_class.getState, elem)
		if (ok and type(elem_state) == "table") then
			return elem_state
		end
		local ok2, elem_state2 = pcall(elem_class.getState, id)
		if (ok2 and type(elem_state2) == "table") then
			return elem_state2
		end
	end
	if (type(elem.getState) == "function") then
		local ok, elem_state = pcall(function() return elem:getState() end)
		if (ok and type(elem_state) == "table") then
			return elem_state
		end
	end
	return elem
end

local function fallback_node(elem, visible_only, depth, seen)
	if (type(elem) ~= "table" or seen[elem] or depth > 16) then
		return nil
	end
	if (visible_only and rawget(elem, "visible") == false) then
		return nil
	end
	seen[elem] = true
	local node = {
		id = elem_id_of(elem),
		globalid = elem.globalid,
		role = elem.role,
		label = elem.label,
		text = elem.text,
	}
	local children = nil
	for _, field in ipairs({ "child", "children", "childElements", "elements" }) do
		if (type(elem[field]) == "table") then
			children = elem[field]
			break
		end
	end
	if (children ~= nil) then
		node.children = {}
		for _, child in ipairs(children) do
			local child_node = fallback_node(child, visible_only, depth + 1, seen)
			if (child_node ~= nil) then
				table.insert(node.children, child_node)
			end
		end
	end
	seen[elem] = nil
	return node
end

local function call_inject(op_name, ...)
	local elem_class = get_ui_element_class()
	if (elem_class == nil or type(elem_class[op_name]) ~= "function") then
		fail("UIElement." .. op_name .. " is not available")
	end
	local nargs = select("#", ...)
	local args = { ... }
	local ok, result = pcall(function() return elem_class[op_name](unpack(args, 1, nargs)) end)
	if (not ok) then
		fail("UIElement." .. op_name .. " failed: " .. tostring(result))
	end
	if (result == nil) then
		return true
	end
	return result
end

local function is_down_state(value, default_down)
	if (value == nil) then
		return default_down
	end
	if (value == true or value == 1 or value == "1") then
		return true
	end
	if (value == false or value == 0 or value == "0") then
		return false
	end
	if (type(value) == "string") then
		local lowered = value:lower()
		if (lowered == "down") then
			return true
		elseif (lowered == "up") then
			return false
		end
	end
	return default_down
end

-------------------------------------------------------------------------------
-- Commands. Each handler returns a result value, or DEFERRED when the reply
-- is sent later (frame.wait). Handlers signal errors by raising.
-------------------------------------------------------------------------------

local commands = {}

commands["ping"] = function(params)
	return {
		pong = true,
		version = _G.TORIBASH_VERSION,
		build = _G.BUILD_VERSION,
		platform = _G.PLATFORM,
		agent = true,
	}
end

commands["status"] = function(params)
	local result = {
		version = _G.TORIBASH_VERSION,
		build = _G.BUILD_VERSION,
		platform = _G.PLATFORM,
		agent = true,
		frame = state.frame,
		lastScript = state.lastScript,
		clock = clock_now(),
	}
	if (_G.agent_test_mode ~= nil) then
		local ok_test, active = pcall(agent_test_mode)
		result.testMode = ok_test and active == true or false
	else
		result.testMode = false
	end
	local ok_mobile, mobile = pcall(function() return is_mobile() end)
	if (ok_mobile) then
		result.mobile = mobile
	end
	local ok_world, world = pcall(function() return get_world_state() end)
	if (ok_world and type(world) == "table") then
		result.world = world
	end
	return result
end

commands["help"] = function(params)
	local names = {}
	for name in pairs(commands) do
		table.insert(names, name)
	end
	table.sort(names)
	return names
end

commands["script.load"] = function(params)
	local path = require_string(params, "path")
	if (_G.agent_load_script == nil) then
		fail("agent_load_script native is not available")
	end
	local ok, err = agent_load_script(path)
	if (not ok) then
		fail(err or ("failed to load script: " .. path))
	end
	state.lastScript = path
	return { loaded = path }
end

commands["script.reload"] = function(params)
	if (state.lastScript == nil) then
		fail("no script has been loaded yet")
	end
	if (_G.agent_load_script == nil) then
		fail("agent_load_script native is not available")
	end
	local ok, err = agent_load_script(state.lastScript)
	if (not ok) then
		fail(err or ("failed to reload script: " .. state.lastScript))
	end
	return { loaded = state.lastScript }
end

commands["script.unload"] = function(params)
	if (_G.agent_unload_script ~= nil) then
		agent_unload_script()
	end
	local unloaded = state.lastScript
	state.lastScript = nil
	return { unloaded = unloaded }
end

commands["quit"] = function(params)
	local code = params.code
	if (code == nil) then
		code = 0
	end
	if (type(code) ~= "number") then
		fail("invalid parameter: code (must be a number)")
	end
	code = math.floor(code)
	if (_G.agent_request_quit == nil) then
		fail("agent_request_quit native is not available")
	end
	local ok, err = pcall(agent_request_quit, code)
	if (not ok) then
		fail(err)
	end
	return { quitting = true, code = code }
end
commands["app.quit"] = commands["quit"]

commands["window.size"] = function(params)
	if (_G.get_window_size == nil) then
		fail("get_window_size native is not available")
	end
	local ok, w, h, rw, rh = pcall(get_window_size)
	if (not ok) then
		fail(w)
	end
	return { width = w, height = h, rawWidth = rw, rawHeight = rh }
end

commands["window.resize"] = function(params)
	local width = math.floor(require_number(params, "width"))
	local height = math.floor(require_number(params, "height"))
	if (_G.set_window_size == nil) then
		fail("set_window_size native is not available")
	end
	local ok, result, err = pcall(set_window_size, width, height)
	if (not ok) then
		fail(result)
	end
	if (result == false) then
		fail(err or "failed to resize window")
	end
	return { resized = true, width = width, height = height }
end

commands["lua.eval"] = function(params)
	local code = require_string(params, "code")
	local fn, load_err = loadstring("return " .. code, "agent_eval")
	if (fn == nil) then
		fn, load_err = loadstring(code, "agent_eval")
	end
	if (fn == nil) then
		fail(load_err or "failed to compile code")
	end
	local results = { call_protected(fn) }
	if (not results[1]) then
		fail(results[2] or "evaluation failed")
	end
	table.remove(results, 1)
	if (#results == 0) then
		return {}
	elseif (#results == 1) then
		return results[1]
	else
		return results
	end
end

commands["ui.tree"] = function(params)
	local elem_class = get_ui_element_class()
	local visible_only = params.visibleOnly == true
	if (elem_class ~= nil and type(elem_class.getTree) == "function") then
		local ok, tree = pcall(elem_class.getTree, params.globalid, { visibleOnly = visible_only })
		if (ok and tree ~= nil) then
			return tree
		end
		local ok2, tree2 = pcall(elem_class.getTree, params.globalid)
		if (ok2 and tree2 ~= nil) then
			return tree2
		end
		local ok3, tree3 = pcall(elem_class.getTree)
		if (ok3 and tree3 ~= nil) then
			return tree3
		end
	end
	if (elem_class ~= nil and type(elem_class.dumpTree) == "function") then
		local ok, dumped = pcall(elem_class.dumpTree, params.globalid)
		if (ok and dumped ~= nil) then
			return { tree = dumped }
		end
	end
	-- Fallback: build a shallow tree from UIElementManager roots
	local roots = {}
	local manager = _G.UIElementManager
	if (type(manager) == "table") then
		local seen = {}
		for _, root in ipairs(manager) do
			if (params.globalid == nil or (type(root) == "table" and root.globalid == params.globalid)) then
				local node = fallback_node(root, visible_only, 0, seen)
				if (node ~= nil) then
					table.insert(roots, node)
				end
			end
		end
	end
	return roots
end

local function ui_find(params)
	return element_state(require_string(params, "id"))
end
commands["ui.find"] = ui_find
commands["ui.state"] = ui_find

local function ui_get_text(params)
	return call_element_op("getText", require_string(params, "id"))
end
commands["ui.text"] = ui_get_text
commands["ui.get_text"] = ui_get_text
commands["ui.getText"] = ui_get_text

commands["ui.set_text"] = function(params)
	local id = require_string(params, "id")
	if (type(params.text) ~= "string") then
		fail("missing or invalid string parameter: text")
	end
	call_element_op("setText", id, params.text)
	return true
end
commands["ui.setText"] = commands["ui.set_text"]

local function ui_get_value(params)
	return call_element_op("getValue", require_string(params, "id"))
end
commands["ui.value"] = ui_get_value
commands["ui.get_value"] = ui_get_value
commands["ui.getValue"] = ui_get_value

commands["ui.set_value"] = function(params)
	local id = require_string(params, "id")
	if (params.value == nil) then
		fail("missing parameter: value")
	end
	call_element_op("setValue", id, params.value)
	return true
end
commands["ui.setValue"] = commands["ui.set_value"]

commands["ui.click"] = function(params)
	local id = require_string(params, "id")
	local button = params.button
	local result
	if (button ~= nil) then
		result = call_element_op("click", id, button)
	else
		result = call_element_op("click", id)
	end
	if (result == nil) then
		return true
	end
	return result
end

commands["ui.right_click"] = function(params)
	local result = call_element_op("rightClick", require_string(params, "id"))
	if (result == nil) then
		return true
	end
	return result
end
commands["ui.rightClick"] = commands["ui.right_click"]

commands["ui.hover"] = function(params)
	local result = call_element_op("hover", require_string(params, "id"))
	if (result == nil) then
		return true
	end
	return result
end

commands["ui.focus"] = function(params)
	local result = call_element_op("focus", require_string(params, "id"))
	if (result == nil) then
		return true
	end
	return result
end

local function ui_scroll(params)
	local id = require_string(params, "id")
	local elem = resolve_element(id)
	if (elem == nil) then
		fail("UIElement not found: " .. tostring(id))
	end
	local value
	if (params.offset ~= nil) then
		if (type(elem.setScroll) ~= "function") then
			fail("element does not support scrolling: " .. tostring(id))
		end
		local ok, res = pcall(function() return elem:setScroll(require_number(params, "offset"), true) end)
		if (not ok) then
			fail(res)
		end
		value = res
	else
		if (type(elem.scrollBy) ~= "function") then
			fail("element does not support scrolling: " .. tostring(id))
		end
		local delta = params.delta
		if (delta == nil) then
			delta = 1
		end
		if (type(delta) ~= "number") then
			fail("invalid parameter: delta (must be a number)")
		end
		local ok, res = pcall(function() return elem:scrollBy(delta, true) end)
		if (not ok) then
			fail(res)
		end
		value = res
	end
	local maxScroll = nil
	if (type(elem.getMaxScroll) == "function") then
		local ok, res = pcall(function() return elem:getMaxScroll() end)
		if (ok) then
			maxScroll = res
		end
	end
	return { scroll = value, maxScroll = maxScroll }
end
commands["ui.scroll"] = ui_scroll

local function ui_set_open(params, opening)
	local id = require_string(params, "id")
	local elem = resolve_element(id)
	if (elem == nil) then
		fail("UIElement not found: " .. tostring(id))
	end
	local methods
	if (opening) then
		methods = { "openList", "open", "showTooltip", "show" }
	else
		methods = { "closeList", "close", "hideTooltip", "hide" }
	end
	for _, name in ipairs(methods) do
		if (type(elem[name]) == "function") then
			local ok, res = pcall(function() return elem[name](elem) end)
			if (not ok) then
				fail(res)
			end
			return true
		end
	end
	fail("element does not support " .. (opening and "open" or "close") .. ": " .. tostring(id))
end
commands["ui.open"] = function(params) return ui_set_open(params, true) end
commands["ui.close"] = function(params) return ui_set_open(params, false) end

commands["ui.select"] = function(params)
	local id = require_string(params, "id")
	local elem = resolve_element(id)
	if (elem == nil) then
		fail("UIElement not found: " .. tostring(id))
	end
	local fire = params.fire ~= false
	local index = params.index
	if (index == nil) then
		index = params.selectedIndex
	end
	if (index ~= nil) then
		if (type(index) ~= "number") then
			fail("invalid parameter: index (must be a number)")
		end
		if (type(elem.selectIndex) == "function") then
			local ok, res = pcall(function() return elem:selectIndex(math.floor(index), fire) end)
			if (not ok) then
				fail(res)
			end
			return res
		elseif (type(elem.setSelectedIndex) == "function") then
			local ok, res = pcall(function() return elem:setSelectedIndex(math.floor(index), fire) end)
			if (not ok) then
				fail(res)
			end
			return res
		end
		fail("element does not support index selection: " .. tostring(id))
	end
	if (params.value == nil) then
		fail("missing parameter: value or index")
	end
	if (type(elem.setValue) ~= "function") then
		fail("element does not support selection: " .. tostring(id))
	end
	local ok, res = pcall(function() return elem:setValue(params.value, fire) end)
	if (not ok) then
		fail(res)
	end
	return res
end

local function ui_type_text(params)
	local id = require_string(params, "id")
	if (type(params.text) ~= "string") then
		fail("missing or invalid string parameter: text")
	end
	local result = call_element_op("typeText", id, params.text)
	if (result == nil) then
		return true
	end
	return result
end
commands["ui.type"] = ui_type_text
commands["ui.typeText"] = ui_type_text
commands["ui.type_text"] = ui_type_text

commands["input.mouse_move"] = function(params)
	local x = require_number(params, "x")
	local y = require_number(params, "y")
	return call_inject("injectMouseMove", x, y)
end

commands["input.mouse_button"] = function(params)
	local button = params.button
	if (button == nil) then
		button = 1
	end
	local x = params.x
	if (x == nil) then
		x = _G.MOUSE_X or 0
	end
	local y = params.y
	if (y == nil) then
		y = _G.MOUSE_Y or 0
	end
	if (is_down_state(params.state, true)) then
		return call_inject("injectMouseDown", button, x, y)
	else
		return call_inject("injectMouseUp", button, x, y)
	end
end

commands["input.click"] = function(params)
	local x = require_number(params, "x")
	local y = require_number(params, "y")
	local button = params.button
	if (button ~= nil) then
		return call_inject("injectClick", x, y, button)
	end
	return call_inject("injectClick", x, y)
end

commands["input.key"] = function(params)
	if (params.key == nil or params.key == "") then
		fail("missing parameter: key")
	end
	if (is_down_state(params.state, true)) then
		return call_inject("injectKeyDown", params.key)
	else
		return call_inject("injectKeyUp", params.key)
	end
end

commands["input.text"] = function(params)
	local text = require_string(params, "text")
	return call_inject("injectText", text)
end

commands["frame.wait"] = function(params, id)
	local frames = params.frames
	if (frames == nil) then
		frames = 1
	end
	if (type(frames) ~= "number" or frames < 0) then
		fail("invalid parameter: frames (must be a number >= 0)")
	end
	frames = math.floor(frames)
	if (frames == 0) then
		return { frame = state.frame }
	end
	table.insert(state.pending, { id = id, target = state.frame + frames })
	return DEFERRED
end

commands["frame.now"] = function(params)
	return { frame = state.frame }
end

commands["game.step"] = function(params)
	local frames = params.frames
	if (frames == nil) then
		frames = 1
	end
	if (type(frames) ~= "number" or frames < 0) then
		fail("invalid parameter: frames (must be a number >= 0)")
	end
	if (_G.run_frames ~= nil) then
		local ok, err = pcall(run_frames, math.floor(frames))
		if (not ok) then
			fail(err)
		end
	end
	return { frames = math.floor(frames) }
end
commands["frame.step"] = commands["game.step"]

commands["clock.get"] = function(params)
	return { seconds = clock_now() }
end

commands["clock.set"] = function(params)
	local seconds = require_number(params, "seconds")
	set_clock_override(seconds)
	return { seconds = clock_now() }
end

commands["clock.advance"] = function(params)
	local delta = require_number(params, "delta")
	local base = state.clockOverride
	if (base == nil) then
		base = clock_now()
	end
	set_clock_override(base + delta)
	return { seconds = clock_now() }
end

commands["clock.reset"] = function(params)
	clear_clock_override()
	return { seconds = clock_now() }
end

commands["log.tail"] = function(params)
	local limit = params.limit
	if (type(limit) ~= "number" or limit < 0) then
		limit = 20
	end
	limit = math.floor(limit)
	local entries = {}
	if (_G.get_lua_error_log ~= nil) then
		local ok, log = pcall(get_lua_error_log)
		if (ok and type(log) == "table") then
			entries = log
		end
	end
	local start = math.max(1, #entries - limit + 1)
	local result = {}
	for i = start, #entries do
		table.insert(result, entries[i])
	end
	return result
end

commands["log.last"] = function(params)
	if (_G.get_last_lua_error ~= nil) then
		local ok, err = pcall(get_last_lua_error)
		if (ok) then
			return err
		end
	end
	return nil
end

commands["log.clear"] = function(params)
	if (_G.clear_lua_error_log ~= nil) then
		pcall(clear_lua_error_log)
	end
	return true
end

commands["screenshot"] = function(params)
	local filename = require_string(params, "filename")
	if (_G.screenshot == nil) then
		fail("screenshot native is not available")
	end
	local ok, result
	if (params.filetype ~= nil) then
		ok, result = pcall(screenshot, filename, params.filetype)
	else
		ok, result = pcall(screenshot, filename)
	end
	if (not ok) then
		fail(result)
	end
	return { file = filename, result = result }
end

commands["hooks.list"] = function(params)
	local result = {}
	if (_G.get_hooks ~= nil) then
		local ok, hooks = pcall(get_hooks)
		if (ok and type(hooks) == "table") then
			for event, sets in pairs(hooks) do
				local names = {}
				if (type(sets) == "table") then
					for name in pairs(sets) do
						table.insert(names, tostring(name))
					end
				end
				table.sort(names)
				result[tostring(event)] = names
			end
		end
	end
	return result
end

commands["options.get"] = function(params)
	local name = require_string(params, "name")
	if (_G.get_option == nil) then
		fail("get_option native is not available")
	end
	local ok, value = pcall(get_option, name)
	if (not ok) then
		fail(value)
	end
	return { name = name, value = value }
end

commands["options.set"] = function(params)
	local name = require_string(params, "name")
	if (params.value == nil) then
		fail("missing parameter: value")
	end
	if (_G.set_option == nil) then
		fail("set_option native is not available")
	end
	local ok, err = pcall(set_option, name, params.value)
	if (not ok) then
		fail(err)
	end
	return true
end

commands["game.state"] = function(params)
	if (_G.get_world_state == nil) then
		fail("get_world_state native is not available")
	end
	local ok, world = pcall(get_world_state)
	if (not ok) then
		fail(world)
	end
	return world
end

-------------------------------------------------------------------------------
-- Request handling
-------------------------------------------------------------------------------

local function handle_line(line)
	local ok_decode, request = pcall(function() return JSON.decode(line) end)
	if (not ok_decode or type(request) ~= "table") then
		respond_error(nil, "invalid JSON request: " .. tostring(ok_decode and "request is not an object" or request))
		return
	end
	local id = request.id
	local cmd = request.cmd
	if (cmd == nil) then
		cmd = request.method
	end
	if (type(cmd) ~= "string" or cmd == "") then
		respond_error(id, "missing or invalid command (expected a string 'cmd')")
		return
	end
	local handler = commands[cmd]
	if (handler == nil) then
		respond_error(id, "unknown command: " .. cmd, "unknown_command")
		return
	end
	local params = request.params
	if (params ~= nil and type(params) ~= "table") then
		respond_error(id, "params must be an object")
		return
	end
	local results = { call_protected(function() return handler(params or {}, id) end) }
	if (not results[1]) then
		respond_error(id, tostring(results[2] or "command failed"))
		return
	end
	if (results[2] == DEFERRED) then
		return
	end
	respond_ok(id, results[2])
end

local function flush_pending()
	if (#state.pending == 0) then
		return
	end
	local remaining = {}
	for _, pending in ipairs(state.pending) do
		if (state.frame >= pending.target) then
			respond_ok(pending.id, { frame = state.frame })
		else
			table.insert(remaining, pending)
		end
	end
	state.pending = remaining
end

_G.tb_agent_poll = function()
	state.frame = state.frame + 1
	flush_pending()
	if (_G.agent_next_line == nil) then
		return
	end
	for _ = 1, MAX_LINES_PER_POLL do
		local ok, line = pcall(_G.agent_next_line)
		if (not ok or line == nil) then
			break
		end
		handle_line(line)
	end
end

return {
	commands = commands,
	state = state,
}
