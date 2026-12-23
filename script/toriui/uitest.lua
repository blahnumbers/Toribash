-- toriui/uitest.lua
-- Lightweight in-game UI test harness for toriui.uielement / toriui.ui.
--
-- Usage (from any script, after building UI with explicit ids):
--   local T = require("toriui.uitest")
--   T.run("ok button clicks", function()
--       local btn = T.mustFind("ok")
--       T.assertTrue(btn.displayed, "ok button is displayed")
--       T.click(btn)
--       T.setValue(T.mustFind("name"), "alice")
--       T.assertEqual(T.getText(T.mustFind("name")), "alice")
--   end)
--   T.runAll({
--       name_field = function() ... end,
--       { name = "toggle flips", fn = function() ... end },
--   }, { exit = true })      -- optional: sends the result to --test exit code
--   echo(T.report())          -- or inspect T.results directly
--   T.dump()                  -- JSON snapshot of the element tree
--
-- Assertions raise Lua errors (caught by T.run); frame-based callbacks use
-- `pre_draw` hooks via T.waitFrames/T.after. Set `T.silent = true` to
-- suppress per-test chat logging.

local T = {}

-- Core is a global set by toriui.uielement. Require it for standalone use,
-- but tolerate failure so stubbed test harnesses can install a global.
pcall(require, "toriui.uielement")

local function UE()
	return _G.UIElement
end

-- JSON encoder: prefer the real toriui.json, keep a tiny fallback so
-- T.dump() still works if the library is unavailable.
local jsonLib = _G.JSON
if (type(jsonLib) ~= "table") then
	local ok, ret = pcall(require, "toriui.json")
	if (ok and type(ret) == "table") then
		jsonLib = ret
	end
	jsonLib = jsonLib or _G.JSON
end

local function jsonEncodeFallback(v, seen)
	local tv = type(v)
	if (tv == "string") then
		return string.format("%q", v)
	elseif (tv == "number" or tv == "boolean") then
		return tostring(v)
	elseif (tv == "table") then
		seen = seen or {}
		if (seen[v]) then
			return "null"
		end
		seen[v] = true
		local n = #v
		local count = 0
		for _ in pairs(v) do
			count = count + 1
		end
		local parts = {}
		if (n > 0 and count == n) then
			for i = 1, n do
				parts[i] = jsonEncodeFallback(v[i], seen)
			end
			seen[v] = nil
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local keys = {}
		for k in pairs(v) do
			table.insert(keys, k)
		end
		table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
		for _, k in ipairs(keys) do
			table.insert(parts, string.format("%q", tostring(k)) .. ":" .. jsonEncodeFallback(v[k], seen))
		end
		seen[v] = nil
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return "null"
end

local function jsonEncode(v)
	if (jsonLib and type(jsonLib.encode) == "function") then
		local ok, res = pcall(jsonLib.encode, v)
		if (ok and type(res) == "string") then
			return res
		end
	end
	local ok, res = pcall(jsonEncodeFallback, v)
	if (ok and type(res) == "string") then
		return res
	end
	return "null"
end

local function rawEcho(msg)
	if (type(_G.echo) == "function") then
		pcall(_G.echo, msg)
	elseif (type(_G.print) == "function") then
		pcall(_G.print, msg)
	end
end

local function logError(msg)
	local files = _G.Files
	if (files and type(files.LogError) == "function") then
		pcall(files.LogError, msg)
	end
	rawEcho(msg)
end

local function truncate(s, maxLen)
	maxLen = maxLen or 300
	if (#s > maxLen) then
		return string.sub(s, 1, maxLen) .. "..."
	end
	return s
end

local function fmt(v)
	local tv = type(v)
	if (v == nil) then
		return "nil"
	elseif (tv == "string") then
		return truncate(string.format("%q", v))
	elseif (tv == "number" or tv == "boolean") then
		return tostring(v)
	elseif (tv == "table") then
		-- Avoid dumping (cyclic) UIElement tables via JSON.
		if (v.globalid ~= nil and (v.pos ~= nil or v.size ~= nil or v.child ~= nil)) then
			return "<UIElement id=" .. tostring(v.id or v.name or "?") ..
				" globalid=" .. tostring(v.globalid) .. ">"
		end
		return truncate(jsonEncode(v))
	elseif (tv == "function") then
		return "<function>"
	end
	return "<" .. tv .. ">"
end

local function describe(elem)
	if (type(elem) ~= "table") then
		return tostring(elem)
	end
	return "id=" .. tostring(elem.id or elem.name or "?") ..
		" globalid=" .. tostring(elem.globalid)
end

local function fail(msg)
	error(tostring(msg), 3)
end

function T.fail(msg)
	error(tostring(msg or "assertion failed"), 2)
end

-- ---------------------------------------------------------------------------
-- Assertions (raise on failure; returning true on success)
-- ---------------------------------------------------------------------------

function T.assert(cond, msg)
	if (not cond) then
		fail(msg or "assertion failed")
	end
	return true
end

function T.assertTrue(cond, msg)
	if (not cond) then
		fail((msg and (msg .. ": ") or "") .. "expected truthy, got " .. fmt(cond))
	end
	return true
end

function T.assertFalse(cond, msg)
	if (cond) then
		fail((msg and (msg .. ": ") or "") .. "expected falsy, got " .. fmt(cond))
	end
	return true
end

function T.assertNil(v, msg)
	if (v ~= nil) then
		fail((msg and (msg .. ": ") or "") .. "expected nil, got " .. fmt(v))
	end
	return true
end

function T.assertNotNil(v, msg)
	if (v == nil) then
		fail((msg and (msg .. ": ") or "") .. "expected non-nil value")
	end
	return true
end

function T.assertEqual(actual, expected, msg)
	if (actual ~= expected) then
		fail((msg and (msg .. ": ") or "") .. "expected " .. fmt(expected) .. ", got " .. fmt(actual))
	end
	return true
end

function T.assertNotEqual(actual, unexpected, msg)
	if (actual == unexpected) then
		fail((msg and (msg .. ": ") or "") .. "expected value != " .. fmt(unexpected) .. ", got " .. fmt(actual))
	end
	return true
end

local function deepEqual(a, b, seen)
	if (a == b) then
		return true
	end
	if (type(a) ~= "table" or type(b) ~= "table") then
		return false
	end
	seen = seen or {}
	if (seen[a] == b) then
		return true
	end
	seen[a] = b
	local countA = 0
	for k, v in pairs(a) do
		countA = countA + 1
		if (not deepEqual(v, b[k], seen)) then
			return false
		end
	end
	local countB = 0
	for _ in pairs(b) do
		countB = countB + 1
	end
	return countA == countB
end

function T.assertDeepEqual(actual, expected, msg)
	if (not deepEqual(actual, expected)) then
		fail((msg and (msg .. ": ") or "") .. "expected (deep) " .. fmt(expected) .. ", got " .. fmt(actual))
	end
	return true
end

function T.assertNear(a, b, eps, msg)
	if (type(a) ~= "number" or type(b) ~= "number") then
		fail((msg and (msg .. ": ") or "") .. "assertNear requires numbers, got " .. fmt(a) .. " and " .. fmt(b))
	end
	eps = tonumber(eps) or 1e-6
	if (math.abs(a - b) > eps) then
		fail((msg and (msg .. ": ") or "") .. "expected " .. tostring(b) .. " +/- " .. tostring(eps) ..
			", got " .. tostring(a) .. " (diff " .. tostring(math.abs(a - b)) .. ")")
	end
	return true
end

function T.assertContains(haystack, needle, msg)
	if (type(haystack) == "string") then
		if (type(needle) ~= "string" and type(needle) ~= "number") then
			fail((msg and (msg .. ": ") or "") .. "assertContains needle must be a string for string haystacks, got " .. fmt(needle))
		end
		if (not string.find(haystack, tostring(needle), 1, true)) then
			fail((msg and (msg .. ": ") or "") .. "expected " .. fmt(haystack) ..
				" to contain " .. fmt(needle))
		end
	elseif (type(haystack) == "table") then
		for _, v in pairs(haystack) do
			if (v == needle) then
				return true
			end
		end
		fail((msg and (msg .. ": ") or "") .. "expected table to contain " .. fmt(needle))
	else
		fail((msg and (msg .. ": ") or "") .. "assertContains requires a string or table haystack, got " .. fmt(haystack))
	end
	return true
end

-- ---------------------------------------------------------------------------
-- Test runner
-- ---------------------------------------------------------------------------

T.results = {}
T.silent = false

local function logLine(msg)
	if (not T.silent) then
		rawEcho(msg)
	end
end

function T.run(name, fn)
	local testName = tostring(name or ("test" .. (#T.results + 1)))
	if (type(fn) ~= "function") then
		local err = "test did not provide a function"
		table.insert(T.results, { name = testName, ok = false, error = err })
		logLine("[uitest] FAIL " .. testName .. ": " .. err)
		return false, err
	end
	local ok, err = pcall(fn)
	if (ok) then
		table.insert(T.results, { name = testName, ok = true })
		logLine("[uitest] PASS " .. testName)
		return true, nil
	end
	local errStr = tostring(err)
	table.insert(T.results, { name = testName, ok = false, error = errStr })
	logLine("[uitest] FAIL " .. testName .. ": " .. errStr)
	return false, errStr
end

---Requests game exit with a pass/fail exit code via the --test runner
---natives (`agent_report_result`). Returns the exit code, or nil when the
---natives are unavailable (e.g. headless/plain Lua).
function T.finish(passed, failed)
	passed = tonumber(passed) or 0
	failed = tonumber(failed) or 0
	if (type(_G.agent_report_result) == "function") then
		if (type(_G.agent_test_mode) == "function") then
			local okMode, active = pcall(_G.agent_test_mode)
			if (not okMode or not active) then
				return nil
			end
		end
		local ok, code = pcall(_G.agent_report_result, passed, failed)
		if (ok) then
			return code
		end
	end
	return nil
end

function T.runAll(tests, opts)
	if (type(tests) ~= "table") then
		error("T.runAll(tests) requires an array or name->fn map", 2)
	end
	local passed, failed = 0, 0
	local function runOne(name, fn)
		local ok = T.run(name, fn)
		if (ok) then
			passed = passed + 1
		else
			failed = failed + 1
		end
	end

	local isArray = (#tests > 0)
	if (isArray) then
		for _, entry in ipairs(tests) do
			if (type(entry) == "table") then
				runOne(entry.name or entry[1], entry.fn or entry.func or entry[2])
			elseif (type(entry) == "function") then
				runOne(nil, entry)
			end
		end
	else
		local keys = {}
		for k, v in pairs(tests) do
			if (type(k) == "string" and type(v) == "function") then
				table.insert(keys, k)
			end
		end
		table.sort(keys)
		for _, k in ipairs(keys) do
			runOne(k, tests[k])
		end
	end

	logLine("[uitest] " .. tostring(passed) .. " passed, " .. tostring(failed) .. " failed")
	if (type(opts) == "table" and (opts.exit or opts.exitOnComplete or opts.quit)) then
		T.finish(passed, failed)
	end
	return passed, failed
end

function T.report()
	local passed, failed = 0, 0
	local lines = {}
	for _, r in ipairs(T.results) do
		if (r.ok) then
			passed = passed + 1
		else
			failed = failed + 1
			table.insert(lines, "FAIL " .. tostring(r.name) .. ": " .. tostring(r.error))
		end
	end
	local total = passed + failed
	local summary = "[uitest] " .. tostring(passed) .. " passed, " .. tostring(failed) ..
		" failed, " .. tostring(total) .. " total"
	if (#lines > 0) then
		summary = summary .. "\n" .. table.concat(lines, "\n")
	end
	return summary, passed, failed
end

T.summary = T.report

function T.reset()
	for i = #T.results, 1, -1 do
		table.remove(T.results, i)
	end
	return T.results
end

-- ---------------------------------------------------------------------------
-- Element lookup / introspection
-- ---------------------------------------------------------------------------

local function findFallback(id)
	local roots = {}
	local ue = UE()
	if (ue and type(ue.getAll) == "function") then
		local ok, all = pcall(function() return ue.getAll() end)
		if (ok and type(all) == "table") then
			roots = all
		end
	end
	if (#roots == 0 and type(_G.UIElementManager) == "table") then
		roots = _G.UIElementManager
	end

	local seen = {}
	local function search(elem)
		if (type(elem) ~= "table" or seen[elem]) then
			return nil
		end
		seen[elem] = true
		if (elem.id ~= nil and elem.id == id) then
			return elem
		end
		local children = elem.child or elem.children
		if (type(children) == "table") then
			for _, child in ipairs(children) do
				local found = search(child)
				if (found) then
					return found
				end
			end
		end
		return nil
	end

	for _, root in ipairs(roots) do
		local found = search(root)
		if (found) then
			return found
		end
	end
	return nil
end

local function findElement(id)
	local ue = UE()
	if (ue and type(ue.find) == "function") then
		local ok, res = pcall(function() return ue.find(id) end)
		if (ok and res ~= nil) then
			return res
		end
	end
	return findFallback(id)
end

T.find = findElement

local function resolveTarget(target, action, allowDestroyed)
	local elem = target
	if (type(target) == "string") then
		elem = findElement(target)
		if (elem == nil) then
			fail(action .. ": element not found: " .. target)
		end
	elseif (type(target) ~= "table") then
		fail(action .. ": expected an element or id string, got " .. type(target))
	end
	if (not allowDestroyed and elem.destroyed) then
		fail(action .. ": element is destroyed (" .. describe(elem) .. ")")
	end
	return elem
end

function T.mustFind(id, opts)
	local elem = findElement(id)
	if (elem == nil) then
		fail("mustFind: element not found: " .. tostring(id))
	end
	if (elem.destroyed) then
		fail("mustFind: element is destroyed: " .. tostring(id) .. " (" .. describe(elem) .. ")")
	end
	if (type(opts) == "table" and opts.displayed == true and elem.displayed ~= true) then
		fail("mustFind: element is not displayed: " .. tostring(id) .. " (" .. describe(elem) .. ")")
	end
	return elem
end

function T.exists(target)
	if (type(target) == "string") then
		local elem = findElement(target)
		return elem ~= nil and not elem.destroyed
	end
	return type(target) == "table" and not target.destroyed
end

function T.isDisplayed(target)
	local elem = target
	if (type(target) == "string") then
		elem = findElement(target)
	end
	if (type(elem) ~= "table" or elem.destroyed) then
		return false
	end
	return elem.displayed == true
end

function T.mustBeDisplayed(target)
	local elem = resolveTarget(target, "mustBeDisplayed", false)
	if (elem.displayed ~= true) then
		fail("mustBeDisplayed: element is not displayed (" .. describe(elem) .. ")")
	end
	return elem
end

function T.findAll(globalid)
	local ue = UE()
	if (ue and type(ue.getAll) == "function") then
		local ok, all = pcall(function() return ue.getAll(globalid) end)
		if (ok and type(all) == "table") then
			return all
		end
	end
	local roots = {}
	if (type(_G.UIElementManager) == "table") then
		for _, e in ipairs(_G.UIElementManager) do
			if (globalid == nil or e.globalid == globalid) then
				table.insert(roots, e)
			end
		end
	end
	return roots
end

local function boundsFallback(elem)
	if (type(elem) ~= "table") then
		return nil
	end
	if (type(elem.updatePos) == "function") then
		pcall(function() elem:updatePos() end)
	end
	local pos, size = elem.pos or {}, elem.size or {}
	local x = tonumber(pos.x or pos[1]) or 0
	local y = tonumber(pos.y or pos[2]) or 0
	local w = tonumber(size.w or size[1]) or 0
	local h = tonumber(size.h or size[2]) or 0
	return { x = x, y = y, w = w, h = h, x2 = x + w, y2 = y + h, width = w, height = h }
end

function T.getBounds(target)
	local elem = resolveTarget(target, "getBounds", false)
	local ue = UE()
	if (ue and type(ue.getBounds) == "function") then
		local ok, res = pcall(function() return ue.getBounds(elem) end)
		if (ok and type(res) == "table") then
			return res
		end
	end
	local bounds = boundsFallback(elem)
	if (not bounds) then
		fail("getBounds: could not determine bounds for " .. describe(elem))
	end
	return bounds
end

local function textFallback(elem)
	if (type(elem.textfieldstr) == "table" and elem.textfieldstr[1] ~= nil) then
		return tostring(elem.textfieldstr[1])
	end
	if (elem.text ~= nil) then
		return tostring(elem.text)
	end
	return ""
end

function T.getText(target)
	local elem = resolveTarget(target, "getText", false)
	if (rawget(elem, "getText") ~= nil) then
		return elem:getText()
	end
	local ue = UE()
	if (ue and type(ue.getText) == "function") then
		local ok, res = pcall(function() return ue.getText(elem) end)
		if (ok and res ~= nil) then
			return res
		end
		if (not ok) then
			fail("getText: core error: " .. tostring(res))
		end
	end
	return textFallback(elem)
end

function T.setText(target, text)
	local elem = resolveTarget(target, "setText", false)
	text = tostring(text or "")

	if (rawget(elem, "setText") ~= nil) then
		elem:setText(text)
		return elem
	end
	-- Elements created through toriui.ui store their adapted-text settings;
	-- reapplying them guarantees a redraw even if the core setText only
	-- updates the underlying text field.
	if (elem._uiAdapted and not elem.textfield and type(elem.addAdaptedText) == "function") then
		local cfg = elem._uiAdapted
		elem:addAdaptedText(cfg.override or false, text, cfg.x, cfg.y, cfg.font, cfg.align,
			cfg.maxscale or 1, cfg.minscale, cfg.intensity, cfg.shadow, cfg.col1, cfg.col2,
			cfg.textfield or false, cfg.baselineScale)
		elem.text = text
		return elem
	end
	local ue = UE()
	if (ue and type(ue.setText) == "function") then
		local ok, err = pcall(function() ue.setText(elem, text) end)
		if (not ok) then
			fail("setText: core error: " .. tostring(err))
		end
		return elem
	end
	-- Fallback for cores without setText.
	if (elem.textfield) then
		if (type(elem.textfieldstr) == "table") then
			elem.textfieldstr[1] = text
		else
			elem.textfieldstr = { text }
		end
		local lenFn = _G.utf8 and _G.utf8.safe_len
		if (type(lenFn) == "function") then
			local ok, n = pcall(lenFn, text)
			elem.textfieldindex = (ok and n) or #text
		else
			elem.textfieldindex = #text
		end
		elem.str = nil
	else
		elem.text = text
		-- Reapply adapted text when the element was created through
		-- toriui.ui (it stores its settings on the element).
		if (elem._uiAdapted and type(elem.addAdaptedText) == "function") then
			local cfg = elem._uiAdapted
			elem:addAdaptedText(cfg.override or false, text, cfg.x, cfg.y, cfg.font, cfg.align,
				cfg.maxscale or 1, cfg.minscale, cfg.intensity, cfg.shadow, cfg.col1, cfg.col2,
				cfg.textfield or false, cfg.baselineScale)
		end
	end
	return elem
end

function T.getValue(target)
	local elem = resolveTarget(target, "getValue", false)
	if (rawget(elem, "getValue") ~= nil) then
		return elem:getValue()
	end
	local ue = UE()
	if (ue and type(ue.getValue) == "function") then
		local ok, res = pcall(function() return ue.getValue(elem) end)
		if (ok and res ~= nil) then
			return res
		end
		if (not ok) then
			fail("getValue: core error: " .. tostring(res))
		end
	end
	if (elem.value ~= nil) then
		return elem.value
	end
	if (elem.textfield) then
		return textFallback(elem)
	end
	return nil
end

function T.setValue(target, value)
	local elem = resolveTarget(target, "setValue", false)

	if (rawget(elem, "setValue") ~= nil) then
		elem:setValue(value)
		return elem
	end
	local ue = UE()
	if (ue and type(ue.setValue) == "function") then
		local ok, err = pcall(function() ue.setValue(elem, value) end)
		if (not ok) then
			fail("setValue: core error: " .. tostring(err))
		end
		return elem
	end
	-- Fallback: text fields go through setText; everything else stores
	-- `value`, letting toriui.ui toggle wrappers (raw setValue, handled
	-- above) redraw when present.
	if (elem.textfield) then
		return T.setText(elem, value)
	end
	elem.value = value
	if (type(value) == "boolean" and type(elem.setChecked) == "function" and elem._toggleLabel ~= nil) then
		elem:setChecked(value)
	end
	return elem
end

function T.getState(target)
	local elem = resolveTarget(target, "getState", true)
	local ue = UE()
	if (ue and type(ue.getState) == "function") then
		local ok, res = pcall(function() return ue.getState(elem) end)
		if (ok and type(res) == "table") then
			return res
		end
		if (not ok) then
			fail("getState: core error: " .. tostring(res))
		end
	end
	local value = elem.value
	if (type(value) == "table" or type(value) == "function") then
		value = nil
	end
	return {
		displayed = elem.displayed,
		destroyed = elem.destroyed,
		interactive = elem.interactive,
		active = elem.isactive,
		hoverState = elem.hoverState,
		focused = elem.keyboard == true or elem.hoverState == 2,
		value = value,
		text = textFallback(elem)
	}
end

local function snapshotNode(elem, seen)
	seen = seen or {}
	if (seen[elem]) then
		return { id = elem.id, globalid = elem.globalid, cycle = true, children = {} }
	end
	seen[elem] = true
	local value = elem.value
	if (type(value) ~= "number" and type(value) ~= "string" and type(value) ~= "boolean") then
		if (elem.textfield) then
			value = textFallback(elem)
		else
			value = nil
		end
	end
	local node = {
		id = elem.id,
		name = elem.name,
		role = elem.role,
		label = elem.label,
		globalid = elem.globalid,
		displayed = elem.displayed,
		destroyed = elem.destroyed,
		interactive = elem.interactive,
		text = textFallback(elem),
		value = value,
		bounds = boundsFallback(elem),
		children = {}
	}
	local children = elem.child or elem.children
	if (type(children) == "table") then
		for _, child in ipairs(children) do
			table.insert(node.children, snapshotNode(child, seen))
		end
	end
	seen[elem] = nil
	return node
end

function T.tree(globalid, opts)
	local ue = UE()
	if (ue and type(ue.getTree) == "function") then
		local ok, res = pcall(function() return ue.getTree(globalid, opts) end)
		if (ok and res ~= nil) then
			return res
		end
	end
	local roots = {}
	local ue2 = UE()
	if (ue2 and type(ue2.getAll) == "function") then
		local ok, all = pcall(function() return ue2.getAll(globalid) end)
		if (ok and type(all) == "table") then
			for _, e in ipairs(all) do
				if (type(e) == "table" and e.parent == nil and
					(globalid == nil or e.globalid == globalid)) then
					table.insert(roots, e)
				end
			end
		end
	end
	if (#roots == 0 and type(_G.UIElementManager) == "table") then
		for _, e in ipairs(_G.UIElementManager) do
			if (e.parent == nil and (globalid == nil or e.globalid == globalid)) then
				table.insert(roots, e)
			end
		end
	end
	local out = {}
	for _, root in ipairs(roots) do
		table.insert(out, snapshotNode(root, {}))
	end
	return out
end

T.snapshot = T.tree

function T.findInTree(tree, idOrPredicate)
	if (type(tree) ~= "table" or idOrPredicate == nil) then
		return nil
	end
	local function matches(node)
		if (type(idOrPredicate) == "function") then
			local ok, res = pcall(idOrPredicate, node)
			return ok and res == true
		end
		return node.id == idOrPredicate or node.name == idOrPredicate
	end
	local seen = {}
	local function search(node)
		if (type(node) ~= "table" or seen[node]) then
			return nil
		end
		seen[node] = true
		if (matches(node)) then
			return node
		end
		local children = node.children or node.child
		if (type(children) == "table") then
			for _, child in ipairs(children) do
				local found = search(child)
				if (found) then
					return found
				end
			end
		end
		return nil
	end
	-- Accept either a single node or an array of roots.
	if (tree.id ~= nil or tree.children ~= nil or tree.child ~= nil or tree.globalid ~= nil) then
		return search(tree)
	end
	for _, root in ipairs(tree) do
		local found = search(root)
		if (found) then
			return found
		end
	end
	return nil
end

function T.dump(globalid, opts)
	local ue = UE()
	if (ue and type(ue.dumpTree) == "function") then
		local ok, res = pcall(function() return ue.dumpTree(globalid, opts) end)
		if (ok and type(res) == "string") then
			return res
		elseif (ok and type(res) == "table") then
			return jsonEncode(res)
		end
	end
	return jsonEncode(T.tree(globalid, opts))
end

-- ---------------------------------------------------------------------------
-- Semantic actions (drive the core action APIs, with injector fallbacks)
-- ---------------------------------------------------------------------------

local function centerOf(elem)
	local b = T.getBounds(elem)
	return b.x + b.w / 2, b.y + b.h / 2
end

local function callCore(elem, method, ...)
	local ue = UE()
	if (ue and type(ue[method]) == "function") then
		return ue[method](elem, ...)
	end
	return nil
end

local function hasCore(method)
	local ue = UE()
	return ue ~= nil and type(ue[method]) == "function"
end

function T.click(target, button, expectSuccess)
	local expect = true
	local btn = button
	if (type(button) == "table") then
		expect = button.expect ~= false and button.expectSuccess ~= false
		btn = button.button or button.btn
	end
	if (expectSuccess ~= nil) then
		expect = expectSuccess ~= false
	end

	local elem = resolveTarget(target, "click", false)
	if (elem.displayed == false) then
		if (expect == false) then
			return false
		end
		fail("click: element is not displayed (" .. describe(elem) .. ")")
	end

	local res
	if (hasCore("click")) then
		local ok, r = pcall(function() return callCore(elem, "click", btn) end)
		if (not ok) then
			fail("click: core error for " .. describe(elem) .. ": " .. tostring(r))
		end
		res = r
	elseif (type(elem.click) == "function") then
		local ok, r = pcall(function() return elem:click(btn) end)
		if (not ok) then
			fail("click: error for " .. describe(elem) .. ": " .. tostring(r))
		end
		res = r
	elseif (hasCore("injectClick")) then
		-- Injectors take raw coordinates (no target argument).
		local cx, cy = centerOf(elem)
		local ue = UE()
		local ok, r = pcall(function() return ue.injectClick(cx, cy, btn or 1) end)
		if (not ok) then
			fail("click: injectClick error: " .. tostring(r))
		end
		res = r
	else
		fail("click: no click backend available for " .. describe(elem))
	end

	if (not res and expect) then
		fail("click was not handled for " .. describe(elem))
	end
	if (res) then
		return true
	end
	return false
end

function T.hover(target)
	local elem = resolveTarget(target, "hover", false)
	local res
	if (hasCore("hover")) then
		local ok, r = pcall(function() return callCore(elem, "hover") end)
		if (not ok) then
			fail("hover: core error for " .. describe(elem) .. ": " .. tostring(r))
		end
		res = r
	elseif (type(elem.hover) == "function") then
		local ok, r = pcall(function() return elem:hover() end)
		if (not ok) then
			fail("hover: error for " .. describe(elem) .. ": " .. tostring(r))
		end
		res = r
	elseif (hasCore("injectMouseMove")) then
		local cx, cy = centerOf(elem)
		local ue = UE()
		local ok, err = pcall(function() ue.injectMouseMove(cx, cy) end)
		if (not ok) then
			fail("hover: injectMouseMove error: " .. tostring(err))
		end
		res = true
	else
		fail("hover: no hover backend available for " .. describe(elem))
	end
	return res ~= false
end

function T.rightClick(target)
	local elem = resolveTarget(target, "rightClick", false)
	if (elem.displayed == false) then
		fail("rightClick: element is not displayed (" .. describe(elem) .. ")")
	end
	local res
	if (hasCore("rightClick")) then
		local ok, r = pcall(function() return callCore(elem, "rightClick") end)
		if (not ok) then
			fail("rightClick: core error for " .. describe(elem) .. ": " .. tostring(r))
		end
		res = r
	elseif (type(elem.rightClick) == "function") then
		local ok, r = pcall(function() return elem:rightClick() end)
		if (not ok) then
			fail("rightClick: error for " .. describe(elem) .. ": " .. tostring(r))
		end
		res = r
	elseif (hasCore("injectClick")) then
		local cx, cy = centerOf(elem)
		local ue = UE()
		local ok, r = pcall(function() return ue.injectClick(cx, cy, 3) end)
		if (not ok) then
			fail("rightClick: injectClick error: " .. tostring(r))
		end
		res = r
	else
		fail("rightClick: no right-click backend available for " .. describe(elem))
	end
	return res ~= false
end

function T.focus(target)
	local elem = resolveTarget(target, "focus", false)
	local res
	if (hasCore("focus")) then
		local ok, r = pcall(function() return callCore(elem, "focus") end)
		if (not ok) then
			fail("focus: core error for " .. describe(elem) .. ": " .. tostring(r))
		end
		res = r
	elseif (type(elem.focus) == "function") then
		local ok, r = pcall(function() return elem:focus() end)
		if (not ok) then
			fail("focus: error for " .. describe(elem) .. ": " .. tostring(r))
		end
		res = r
	elseif (elem.textfield and type(elem.enableMenuKeyboard) == "function") then
		local ok, err = pcall(function() elem:enableMenuKeyboard() end)
		if (not ok) then
			fail("focus: enableMenuKeyboard error: " .. tostring(err))
		end
		elem.keyboard = true
		res = true
	elseif (elem.keyboard ~= nil or elem.interactive) then
		elem.keyboard = true
		if (elem.interactive) then
			elem.hoverState = 2
		end
		res = true
	else
		fail("focus: no focus backend available for " .. describe(elem))
	end
	return res ~= false
end

function T.typeText(target, text)
	local elem = resolveTarget(target, "typeText", false)
	text = tostring(text or "")

	if (hasCore("typeText")) then
		local ok, r = pcall(function() return callCore(elem, "typeText", text) end)
		if (not ok) then
			fail("typeText: core error for " .. describe(elem) .. ": " .. tostring(r))
		end
		if (r == false) then
			fail("typeText was not handled for " .. describe(elem))
		end
		return elem
	end
	if (type(elem.typeText) == "function") then
		local ok, r = pcall(function() return elem:typeText(text) end)
		if (not ok) then
			fail("typeText: error for " .. describe(elem) .. ": " .. tostring(r))
		end
		if (r == false) then
			fail("typeText was not handled for " .. describe(elem))
		end
		return elem
	end

	-- Fallback: focus best-effort, then inject raw text or drive the
	-- element's own textfield input handlers directly.
	pcall(function() T.focus(elem) end)
	if (hasCore("injectText")) then
		local ue = UE()
		local ok, err = pcall(function() return ue.injectText(text) end)
		if (not ok) then
			fail("typeText: injectText error: " .. tostring(err))
		end
		return elem
	end
	if (elem.textfield and type(elem.textInput) == "function") then
		elem:textInput(text)
		if (type(elem.textInputCustom) == "function") then
			elem.textInputCustom()
		end
		return elem
	end
	fail("typeText: target is not a text field and no injectText backend is available (" ..
		describe(elem) .. ")")
	return elem
end

-- ---------------------------------------------------------------------------
-- Frame waiting
-- ---------------------------------------------------------------------------

local waitCounter = 0

function T.waitFrames(count, callback, name)
	count = math.floor(tonumber(count) or 1)
	if (count < 1) then
		count = 1
	end
	if (type(_G.add_hook) ~= "function" or type(_G.remove_hook) ~= "function") then
		fail("waitFrames: add_hook/remove_hook are not available")
	end

	waitCounter = waitCounter + 1
	local hookName = "__uitestWait_" .. tostring(waitCounter)
	local framesLeft = count
	local done = false

	local handle = { name = hookName, label = name, frames = count }
	local function cancel()
		if (done) then
			return false
		end
		done = true
		pcall(_G.remove_hook, "pre_draw", hookName)
		return true
	end
	handle.cancel = cancel
	handle.isDone = function()
		return done
	end

	_G.add_hook("pre_draw", hookName, function()
		if (done) then
			return
		end
		framesLeft = framesLeft - 1
		if (framesLeft <= 0) then
			done = true
			pcall(_G.remove_hook, "pre_draw", hookName)
			if (type(callback) == "function") then
				local ok, err = pcall(callback)
				if (not ok) then
					local label = name and (" (" .. tostring(name) .. ")") or ""
					logError("[uitest] waitFrames callback error" .. label .. ": " .. tostring(err))
				end
			end
		end
	end)

	return handle
end

T.after = T.waitFrames
T.wait = T.waitFrames

-- ---------------------------------------------------------------------------
-- Misc
-- ---------------------------------------------------------------------------

function T.log(msg)
	local s = tostring(msg)
	rawEcho(s)
	return s
end

return T
