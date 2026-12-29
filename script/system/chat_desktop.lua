---The desktop chat: messages, tabs, the input with its emoji and suggestions, and the scrollbar.
---Only the looks and the mouse and keyboard: what was said and which tabs there are is chat_manager.lua's (as of 5.80)
---
---@author surge

require("system.chat_manager")
local tab_bar = require("system.chat_desktop_tabs")
local text_layout = require("system.chat_text")
local emojis = require("system.chat_emoji")
local suggestions = require("system.chat_suggestions")

local HOOK_SET = "desktopChat"
local INPUT_GLOBAL_ID, SUGGESTIONS_GLOBAL_ID, SCROLL_GLOBAL_ID = 1021, 1022, 1023

---Where things are, from the window's bottom left corner
local LEFT = 8
local MESSAGES_BOTTOM = 127
local INPUT_BOTTOM = 82
local INPUT_HEIGHT = 34
local TAB_GAP = 6
local LINE_HEIGHT = 18
---How many lines show, and with the chat toggle key pressed
local LINES_SHOWN, LINES_SHORT = 18, 5
local MAX_ROW_WIDTH, MIN_ROW_WIDTH = 540, 80
---Space the row leaves to its right for the game's own buttons
local RIGHT_SPACE = 200
local EMOJI_BUTTON_SPACE = 38
local TEXT_PADDING = 11
local SCROLLBAR_WIDTH = 12
local WHEEL_LINES = 3
local BACKGROUND_PADDING = 6

---@type ChatTextStyle
local style = { font = FONTS.SMALL, scale = 1, width = 0, emoji = 18, emoji_y = 1 }

local KEY_TAB, KEY_ENTER, KEY_KEYPAD_ENTER, KEY_UP, KEY_DOWN = 9, 13, 271, 273, 274
---The most bytes the client takes in one message
local MAX_INPUT = 255
---Seconds the text has to stay the same before suggestions show by themselves
local TYPING_DELAY = 0.5
local SUGGESTION_HEIGHT = 34
local MAX_SUGGESTIONS_SHOWN = 6

local INPUT_COLOUR = { 32 / 255, 32 / 255, 32 / 255 }

---Width of the whole row: the input, or a line of messages with the scrollbar
---@return number
local function get_row_width()
	return math.max(MIN_ROW_WIDTH, math.min(MAX_ROW_WIDTH, WIN_W - RIGHT_SPACE))
end

---Another part of the game covers the chat
---@return boolean
local function is_covered()
	return TB_MENU_MAIN_ISOPEN == 1 or TB_MENU_SPECIAL_SCREEN_ISOPEN == 1
end

---The chat this file draws is the one in use
---@return boolean
local function is_enabled()
	return get_option("legacychat") == 0
end

---@param x number
---@param y number
---@param w number
---@param h number
---@return boolean
local function is_mouse_over(x, y, w, h)
	return MOUSE_X >= x and MOUSE_X <= x + w and MOUSE_Y >= y and MOUSE_Y <= y + h
end

---@param element UIElement?
---@return boolean
local function is_mouse_over_element(element)
	return element ~= nil and is_mouse_over(element.pos.x, element.pos.y, element.size.w, element.size.h)
end

-- Messages ------------------------------------------------------------------------------------------------------------

---How each message was wrapped, kept while the message is
---@type table<ChatLine, ChatTextRow[]>
local layouts = setmetatable({}, { __mode = "k" })
---Every row of the open tab
---@type ChatTextRow[]
local rows = {}
---How many rows the view is above the newest one
local scrolled = 0
local lines_shown = LINES_SHOWN
---@type ChatTextRun?
local hovered_run

---@param line ChatLine
---@return ChatTextRow[]
local function get_layout(line)
	local layout = layouts[line]
	if not layout then
		layout = text_layout.Layout(line, style)
		layouts[line] = layout
	end
	return layout
end

---@param value number
local function scroll_to(value)
	scrolled = math.max(0, math.min(#rows - lines_shown, value))
end

local function rebuild_rows()
	rows, scrolled = {}, 0
	for _, line in ipairs(ChatManager.GetActiveLines()) do
		for _, row in ipairs(get_layout(line)) do
			rows[#rows + 1] = row
		end
	end
end

local function reset_messages()
	style.width = get_row_width() - SCROLLBAR_WIDTH
	layouts = setmetatable({}, { __mode = "k" })
	rebuild_rows()
end

---@param event ChatEvent
---@param value any
local function on_chat_event(event, value)
	if event == "message" then
		if value.tab == ChatManager.ActiveTab then
			local layout = get_layout(value)
			for _, row in ipairs(layout) do
				rows[#rows + 1] = row
			end
			-- Someone reading older messages keeps their place
			if scrolled > 0 then
				scroll_to(scrolled + #layout)
			end
		end
	elseif event == "removed" then
		if value.tab == ChatManager.ActiveTab then
			while rows[1] and rows[1].line == value do
				table.remove(rows, 1)
			end
			scroll_to(scrolled)
		end
	elseif event == "active" or (event == "cleared" and value == ChatManager.ActiveTab) then
		rebuild_rows()
	end
end

---First row that shows, and how many do
---@return integer first
---@return integer count
---@return number top
local function get_visible_rows()
	local count = math.min(#rows, lines_shown)
	return #rows - count - scrolled + 1, count, WIN_H - MESSAGES_BOTTOM - count * LINE_HEIGHT
end

---Whether messages show at all: the chat and HUD options
---@return boolean
local function are_messages_shown()
	return get_option("chat") ~= 0 and get_option("hud") ~= 0
end

---A box behind the lines, by default white behind dark text and black behind light text
---@param x number
---@param y number
---@param w number
---@param h number
---@param lightness number
local function draw_background(x, y, w, h, lightness)
	local opacity = get_option("chatbackground")
	if opacity <= 0 then
		return
	end
	local shade = lightness > 0.5 and 0 or 1
	local colour = text_layout.GetOptionColour("chatbackgroundcolor") or { shade, shade, shade }
	local r = 5
	local x2 = x + w
	x = math.max(0, x)
	w = x2 - x
	set_color(colour[1], colour[2], colour[3], math.min(opacity, 100) / 100)
	draw_quad(x + r, y, w - r * 2, r)
	draw_quad(x, y + r, w, h - r * 2)
	draw_quad(x + r, y + h - r, w - r * 2, r)
	draw_disk(x + r, y + r, 0, r, 12, 1, -180, 90, 0)
	draw_disk(x + w - r, y + r, 0, r, 12, 1, 90, 90, 0)
	draw_disk(x + r, y + h - r, 0, r, 12, 1, -90, 90, 0)
	draw_disk(x + w - r, y + h - r, 0, r, 12, 1, 0, 90, 0)
end

local function draw_messages()
	if #rows == 0 or not are_messages_shown() then
		return
	end
	local first, count, top = get_visible_rows()
	local text_colour = text_layout.GetOptionColour("chattextcolor")
	local name_colour = text_layout.GetOptionColour("chatnamecolor")
	if get_option("chatbackground") > 0 then
		local lightness = 0
		for i = first, first + count - 1 do
			local colour = text_colour or text_layout.GetColour(rows[i])
			lightness = lightness + 0.2126 * colour[1] + 0.7152 * colour[2] + 0.0722 * colour[3]
		end
		draw_background(
			LEFT - BACKGROUND_PADDING, top - BACKGROUND_PADDING,
			style.width + BACKGROUND_PADDING * 2, count * LINE_HEIGHT + BACKGROUND_PADDING * 1.5, lightness / count
		)
	end
	for i = 0, count - 1 do
		local row = rows[first + i]
		text_layout.Draw(row, LEFT, top + i * LINE_HEIGHT, style, text_layout.GetColour(row), 1, text_colour, name_colour,
			hovered_run and hovered_run.link)
	end
end

---Whether a window, a menu or a button is under the mouse
---@return boolean
local function is_mouse_on_ui()
	for _, element in ipairs(UIMouseHandler) do
		if element.hoverState ~= BTN_NONE and is_mouse_over_element(element) then
			return true
		end
	end
	return false
end

---Finds the link or emoji under the mouse
local function update_hovered_run()
	hovered_run = nil
	if #rows == 0 or is_covered() or not are_messages_shown() then
		return
	end
	local first, count, top = get_visible_rows()
	if MOUSE_X < LEFT or MOUSE_X > LEFT + style.width or MOUSE_Y < top or MOUSE_Y >= top + count * LINE_HEIGHT then
		return
	end
	local run = text_layout.GetRunAt(rows[first + math.floor((MOUSE_Y - top) / LINE_HEIGHT)], MOUSE_X - LEFT)
	if run and (run.link or run.emoji) and not is_mouse_on_ui() then
		hovered_run = run
	end
end

---The code of the emoji under the mouse, above it
local function draw_emoji_name()
	if not hovered_run then
		return
	elseif hovered_run.link then
		set_mouse_cursor(1)
		return
	end
	local _, _, top = get_visible_rows()
	local code = hovered_run.emoji.code
	local width = get_string_length(code, FONTS.SMALL) + 16
	local x = LEFT + hovered_run.x
	local y = top + math.floor((MOUSE_Y - top) / LINE_HEIGHT) * LINE_HEIGHT - 28
	set_color(unpack(TB_MENU_DEFAULT_DARKEST_COLOR))
	draw_quad(x, y, width, 24)
	set_color(1, 1, 1, 1)
	draw_text_angle_scale(code, x + 8, y + 3, 0, 1, FONTS.SMALL)
end

-- Input ---------------------------------------------------------------------------------------------------------------

---Holds the input, the emoji button and the picker while the chat is open to type in
---@type UIElement?
local input_root
---@type UIElement?
local field
---@type UIElement?
local input_row
---@type UIElement?
local picker
---What was being typed when a menu took over
local draft = ""
local was_focused = false
---Whether the mouse is over a part of the chat that leaves the input focused when it's clicked
local is_over_chat = false
local keep_focus = false
---Enter counts when it goes down with the input focused: the one that opened the chat, or that picked a word in an
---input method, is only let go here
local enter_pressed = false

---@type UIElement?
local suggestion_root
local suggestions_key, suggestions_at = nil, 0
local is_forced = false
---The text Escape closed the suggestions on, they stay closed until it changes
---@type string?
local dismissed_text

---What clicks on whole characters and carets are measured with: codes are shown as they're typed, not carried out
---@param text string
---@return string
local function show_codes(text)
	return (text:gsub("[!%^%%~]", function(symbol)
		return string.format("!%03d", symbol:byte())
	end))
end

---@param text string
---@return number
local function get_input_length(text)
	return get_string_length(show_codes(text), FONTS.SMALL)
end

---Bytes in front of the caret
---@return integer
local function get_caret()
	return #utf8.safe_sub(field.textfieldstr[1], 0, field.textfieldindex)
end

---@param text string
---@param caret integer? In bytes, at the end when left out
local function set_input(text, caret)
	field.textfieldstr[1] = text
	field.textfieldindex = utf8.safe_len(caret and text:sub(1, caret) or text)
	field:updateLine()
end

local function focus_input()
	if field and not field.keyboard then
		for _, element in ipairs(UIKeyboardHandler) do
			element.keyboard = element.permanentListener
		end
		field.keyboard = true
		field:enableMenuKeyboard()
		disable_camera_movement()
	end
end

local function close_suggestions()
	if suggestion_root then
		suggestion_root:kill()
		suggestion_root = nil
	end
end

local function close_picker()
	if picker then
		picker:kill()
		picker = nil
	end
end

local function close_input()
	if not input_root then
		return
	end
	close_suggestions()
	picker = nil
	if field.keyboard then
		field.keyboard = false
		field:disableMenuKeyboard()
		enable_camera_movement()
	end
	input_root:kill()
	input_root, input_row, field = nil, nil, nil
	suggestions_key, dismissed_text, is_forced = nil, nil, false
	was_focused, keep_focus, enter_pressed = false, false, false
	scrolled = 0
end

---@param code string
local function insert_emoji(code)
	local text, caret = field.textfieldstr[1], get_caret()
	if #text + #code > MAX_INPUT then
		return
	end
	set_input(text:sub(1, caret) .. code .. text:sub(caret + 1), caret + #code)
end

local function toggle_picker()
	if picker then
		close_picker()
		return
	end
	close_suggestions()
	-- Covers the screen so a click anywhere else closes it
	picker = input_root:addChild({ size = { WIN_W, WIN_H }, interactive = true })
	picker:addMouseUpHandler(close_picker)
	local width, height = emojis.GetPickerSize()
	emojis.SpawnPicker(
		picker, math.max(8, input_row.pos.x + input_row.size.w - width), math.max(8, input_row.pos.y - height - 8), 1,
		function(emoji)
			insert_emoji(emoji.code)
			close_picker()
		end, true
	)
end

---The input's rounded white fill and its border, red while it has the keys
local function draw_input_frame()
	local x, y, w, h, r = input_row.pos.x, input_row.pos.y, input_row.size.w, input_row.size.h, 4
	set_color(TB_MENU_UI_TEXT_COLOR[1], TB_MENU_UI_TEXT_COLOR[2], TB_MENU_UI_TEXT_COLOR[3], 180 / 255)
	draw_quad(x + r, y + 1, w - 2 * r, h - 2)
	draw_quad(x + 1, y + r, r - 1, h - 2 * r)
	draw_quad(x + w - r, y + r, r - 1, h - 2 * r)
	set_color(unpack(field.keyboard and TB_MENU_DEFAULT_BG_COLOR or TB_MENU_DEFAULT_INACTIVE_COLOR))
	draw_quad(x + r, y, w - 2 * r, 1)
	draw_quad(x + r, y + h - 1, w - 2 * r, 1)
	draw_quad(x, y + r, 1, h - 2 * r)
	draw_quad(x + w - 1, y + r, 1, h - 2 * r)
	for corner = 0, 3 do
		local right, bottom = corner % 2 == 1, corner >= 2
		local cx, cy = right and x + w - r or x + r, bottom and y + h - r or y + r
		local start = bottom and (right and 0 or -90) or (right and 90 or -180)
		set_color(TB_MENU_UI_TEXT_COLOR[1], TB_MENU_UI_TEXT_COLOR[2], TB_MENU_UI_TEXT_COLOR[3], 180 / 255)
		draw_disk(cx, cy, 0, r - 1, 16, 1, start, 90, 0)
		set_color(unpack(field.keyboard and TB_MENU_DEFAULT_BG_COLOR or TB_MENU_DEFAULT_INACTIVE_COLOR))
		draw_disk(cx, cy, r - 1, r, 16, 1, start, 90, 0)
	end
end

---The part of the text that fits the input: first character shown, how many, and the caret's place
local shown = { text = nil, index = -1, first = 0, part = "", caret_x = 0 }

---Scrolls the text so the caret is in view
local function update_shown_text()
	local text, index = field.textfieldstr[1], field.textfieldindex
	if shown.text == text and shown.index == index then
		return
	end
	local room = field.size.w - TEXT_PADDING * 2
	local first = math.min(shown.first, index)
	while first < index and get_input_length(utf8.safe_sub(text, first + 1, index)) > room do
		first = first + 1
	end
	local length = utf8.safe_len(text)
	-- Shows as much as it can after text was deleted
	while first > 0 and get_input_length(utf8.safe_sub(text, first, length)) <= room do
		first = first - 1
	end
	local last = length
	if get_input_length(utf8.safe_sub(text, first + 1, length)) > room then
		last = index
		while last < length and get_input_length(utf8.safe_sub(text, first + 1, last + 1)) <= room do
			last = last + 1
		end
	end
	shown.text, shown.index, shown.first = text, index, first
	shown.part = show_codes(last > first and utf8.safe_sub(text, first + 1, last) or "")
	shown.caret_x = index > first and get_input_length(utf8.safe_sub(text, first + 1, index)) or 0
end

local function draw_input_text()
	local x, y = field.pos.x + TEXT_PADDING, field.pos.y + (field.size.h - LINE_HEIGHT) / 2 - 1
	if not field.keyboard and field.menuKeyboardId then
		field:disableMenuKeyboard()
	end
	update_shown_text()
	if field.textfieldstr[1] == "" then
		set_color(INPUT_COLOUR[1], INPUT_COLOUR[2], INPUT_COLOUR[3], 0.5)
		draw_text_angle_scale("Type a message...", x, y, 0, 1, FONTS.SMALL)
	else
		set_color(INPUT_COLOUR[1], INPUT_COLOUR[2], INPUT_COLOUR[3], 1)
		draw_text_angle_scale(shown.part, x, y, 0, 1, FONTS.SMALL)
	end
	if field.keyboard and math.floor((UIElement.clock - field.typed_at) * 2) % 2 == 0 then
		set_color(INPUT_COLOUR[1], INPUT_COLOUR[2], INPUT_COLOUR[3], 1)
		draw_quad(math.floor(x + shown.caret_x), field.pos.y + 8, 1, field.size.h - 16)
	end
end

---Puts the caret at the character that was clicked
---@param x number
local function place_caret(x)
	update_shown_text()
	x = x - field.pos.x - TEXT_PADDING
	local text = field.textfieldstr[1]
	local length, index = utf8.safe_len(text), shown.first
	local width = 0
	while index < length do
		local next_width = get_input_length(utf8.safe_sub(text, shown.first + 1, index + 1))
		if (width + next_width) / 2 > x then
			break
		end
		index, width = index + 1, next_width
	end
	field.textfieldindex = index
	field.typed_at = UIElement.clock
end

local function submit()
	if not enter_pressed then
		return
	end
	local text = field.textfieldstr[1]
	close_input()
	draft = ""
	ChatManager.Send(text)
end

---@param key integer
local function on_input_key(key)
	field.typed_at = UIElement.clock
	if key == KEY_ENTER or key == KEY_KEYPAD_ENTER then
		enter_pressed = true
	elseif key == KEY_UP or key == KEY_DOWN then
		set_input(ChatManager.StepHistory(key == KEY_UP))
	elseif key == KEY_TAB then
		local text, caret = field.textfieldstr[1], get_caret()
		local completed, new_caret = suggestions.Complete(suggestions.Get(text, caret, true), text, caret)
		if completed and #completed <= MAX_INPUT then
			set_input(completed, new_caret)
		end
		is_forced, dismissed_text = true, nil
		suggestions_key, suggestions_at = field.textfieldstr[1] .. "|" .. get_caret(), 0
		close_suggestions()
	end
end

---@param text string What the input starts with
local function open_input(text)
	if input_root then
		focus_input()
		return
	end
	if is_covered() then
		return
	end
	input_root = UIElement:new({ globalid = INPUT_GLOBAL_ID, pos = { 0, 0 }, size = { WIN_W, WIN_H } })
	input_row = input_root:addChild({
		pos = { LEFT, WIN_H - INPUT_BOTTOM - INPUT_HEIGHT },
		size = { get_row_width(), INPUT_HEIGHT },
	})
	field = input_row:addChild({
		pos = { 0, 0 },
		size = { input_row.size.w - EMOJI_BUTTON_SPACE, INPUT_HEIGHT },
		interactive = true,
		textfield = true,
		textfieldstr = "",
		textfieldsingleline = true,
		maxLength = MAX_INPUT,
		inputType = KEYBOARD_INPUT.DEFAULT,
		returnKeyType = KEYBOARD_RETURN.SEND,
		bgColor = { 0, 0, 0, 0 },
	})
	field.typed_at = UIElement.clock
	-- The shared text field code finds the start and end of the line with these
	field.textfieldcursorlen = 0
	field.updateLine = function(self)
		self.dispstr, self.strindices = { self.textfieldstr[1] }, { 0, utf8.safe_len(self.textfieldstr[1]) }
	end
	field:updateLine()
	input_row:addCustomDisplay(true, draw_input_frame)
	field:addCustomDisplay(true, draw_input_text)
	field:addMouseHandlers(function(_, x)
		field:enableMenuKeyboard()
		place_caret(x)
	end, nil, function(x)
		if field.hoverState == BTN_DN then
			place_caret(x)
		end
	end)
	-- The shared one takes several letters at once for a device's word suggestion and replaces the last word with them.
	-- Here they come from an input method
	field.textInput = function(input)
		field:textfieldUpdate(input)
	end
	field.textInputCustom = function()
		field.typed_at = UIElement.clock
		-- The client counts bytes
		while #field.textfieldstr[1] > MAX_INPUT do
			set_input(utf8.safe_sub(field.textfieldstr[1], 1, utf8.safe_len(field.textfieldstr[1]) - 1))
		end
		field:updateLine()
	end
	field:addKeyboardHandlers(on_input_key)
	field:addEnterAction(submit)

	local button = input_row:addChild({
		pos = { -34, 0 },
		size = { 34, INPUT_HEIGHT },
		interactive = true,
		shapeType = ROUNDED,
		rounded = 6,
		bgColor = { 0, 0, 0, 0 },
		hoverColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
		pressedColor = TB_MENU_DEFAULT_DARKEST_COLOR,
	})
	-- Light UI mode drops small roundings, but the frame around it always has its own
	button.shapeType = ROUNDED
	button:addChild({ shift = { 5, 5 }, bgImage = emojis.Folder .. emojis.Get(emojis.ButtonCode).file })
	button:addMouseUpHandler(toggle_picker)

	shown.text, shown.first = nil, 0
	set_input(text ~= "" and text or draft)
	draft = ""
	focus_input()
end

-- Suggestions ---------------------------------------------------------------------------------------------------------

---Cuts a text that's too long for one line, only needed in small windows
---@param text string
---@param width number
---@return string
local function fit_line(text, width)
	local function get_width(part)
		local plain = part:gsub("%^%d%d", ""):gsub("%%%d%d%d", "")
		return get_string_length(plain, FONTS.SMALL)
	end
	if get_width(text) <= width then
		return text
	end
	local length = utf8.safe_len(text)
	while length > 0 and get_width(utf8.safe_sub(text, 1, length) .. "...") > width do
		length = length - 1
	end
	-- Not in the middle of a colour code
	return utf8.safe_sub(text, 1, length):gsub("[%^%%]%d*$", "") .. "..."
end

---@param found ChatSuggestion[]
local function build_suggestions(found)
	local x, y, width = input_row.pos.x, input_row.pos.y, input_row.size.w
	local row_height = SUGGESTION_HEIGHT
	local count = math.max(1, math.min(#found, MAX_SUGGESTIONS_SHOWN, math.floor((y - 16) / row_height)))
	local height = count * row_height + 8

	suggestion_root = UIElement:new({
		globalid = SUGGESTIONS_GLOBAL_ID,
		pos = { x, y - height },
		size = { width, height },
		bgColor = TB_MENU_DEFAULT_BG_COLOR,
	})
	local reload, _, _, list_view, list =
		TBMenu:prepareScrollableList(suggestion_root, 4, 4, SCROLLBAR_WIDTH, TB_MENU_DEFAULT_BG_COLOR)
	local elements = {}
	for i, suggestion in ipairs(found) do
		local holder = list:addChild({ pos = { 0, (i - 1) * row_height }, size = { list.size.w, row_height } })
		local row = holder:addChild({
			pos = { 6, 2 },
			size = { holder.size.w - 6, row_height - 4 },
			interactive = true,
			shapeType = ROUNDED,
			rounded = 4,
			bgColor = TB_MENU_DEFAULT_DARKER_COLOR,
			hoverColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
			pressedColor = TB_MENU_DEFAULT_BG_COLOR,
			uiColor = TB_MENU_UI_TEXT_COLOR,
		})
		row:addMouseUpHandler(function()
			if #suggestion.fill <= MAX_INPUT then
				set_input(suggestion.fill)
			end
		end)
		local label = row:addChild({ pos = { 10, 0 }, size = { row.size.w - 20, row.size.h }, uiColor = TB_MENU_UI_TEXT_COLOR })
		local label_text = fit_line(suggestion.text, label.size.w)
		label:addCustomDisplay(false, function()
			label:uiText(label_text, nil, nil, FONTS.SMALL, LEFTMID, 1)
		end)
		holder:hide()
		elements[#elements + 1] = holder
	end
	-- Lists also draw the rows that only partly fit, for bars above and below to cover. The bars are too thin for that
	-- here, so only whole rows show, lined up with the box
	---@param enabled UIElement[]
	list_view.reloadListElements = function(_, _, _, _, enabled)
		for i = #enabled, 1, -1 do
			enabled[i]:hide(true)
			enabled[i] = nil
		end
		local offset = -list.shift.y - list.size.h
		local first = math.floor(offset / row_height + 0.5)
		for i = first + 1, math.min(first + count, #elements) do
			elements[i]:moveTo(0, (i - 1 - first) * row_height + offset)
			elements[i]:show(true)
			enabled[#enabled + 1] = elements[i]
		end
		reload:reload()
	end
	local scroll_bar = TBMenu:spawnScrollBar(list, #elements, row_height)
	scroll_bar:makeScrollBar(list, elements, reload)
	if count >= #found then
		scroll_bar:hide(true)
	end
end

---@type ChatPermissions?
local suggested_for

local function update_suggestions()
	if picker then
		return
	end
	local text = field.textfieldstr[1]
	local key = text .. "|" .. field.textfieldindex
	-- The commands on offer follow the player's place and rights in the room
	local access = suggestions.GetPermissions()
	if suggested_for and (access.level ~= suggested_for.level or access.online ~= suggested_for.online
		or access.fighter ~= suggested_for.fighter) then
		suggested_for = nil
		suggestions_key = nil
	end
	if is_forced and suggestions_at == 0 then
		suggestions_key = key
	elseif key ~= suggestions_key then
		close_suggestions()
		suggestions_key, suggestions_at, is_forced = key, UIElement.clock, false
		if dismissed_text ~= text then
			dismissed_text = nil
		end
	end
	if suggestions_at == nil or dismissed_text == text or UIElement.clock - suggestions_at < TYPING_DELAY then
		return
	end
	-- Once for each text: they only change with it
	suggestions_at, suggested_for = nil, access
	local found = suggestions.Get(text, get_caret(), is_forced)
	if #found > 0 then
		build_suggestions(found)
	end
end

-- Scrollbar -----------------------------------------------------------------------------------------------------------

---@type UIElement?
local scroll_root
---@type UIElement?
local thumb
---Rows there were and that showed when it was built
local scroll_total, scroll_visible = 0, 0
---Where on the thumb it was grabbed, while it's being dragged
---@type number?
local grab_offset

local function destroy_scrollbar()
	if scroll_root then
		scroll_root:kill()
	end
	scroll_root, thumb, grab_offset = nil, nil, nil
end

---Scrolls so the thumb's grabbed point is at `y`
---@param y number
local function drag_to(y)
	local track = thumb.parent
	local travel = track.size.h - thumb.size.h
	if travel <= 0 then
		return
	end
	local fraction = math.max(0, math.min(1, (y - track.pos.y - (grab_offset or thumb.size.h / 2)) / travel))
	scroll_to(math.floor((1 - fraction) * (#rows - lines_shown) + 0.5))
end

---@param x number
---@param y number
---@param height number
local function build_scrollbar(x, y, height)
	scroll_root = UIElement:new({ globalid = SCROLL_GLOBAL_ID, pos = { x, y }, size = { SCROLLBAR_WIDTH, height } })
	local track = scroll_root:addChild({ size = { SCROLLBAR_WIDTH, height }, interactive = true })
	local holder = scroll_root:addChild({ size = { 0, height } })
	thumb = TBMenu:spawnScrollBar(holder, #rows, height / lines_shown)
	thumb:addMouseHandlers(function(button, _, mouse_y)
		if button < 4 then
			grab_offset = mouse_y - thumb.pos.y
		end
	end, function()
		grab_offset = nil
	end, function(_, mouse_y)
		if grab_offset then
			drag_to(mouse_y)
		end
	end, nil, function()
		grab_offset = nil
	end)
	track:addMouseDownHandler(function(button, _, mouse_y)
		if button < 4 then
			drag_to(mouse_y)
		end
	end)
end

local function update_scrollbar()
	if not input_root or #rows <= lines_shown or not are_messages_shown() then
		destroy_scrollbar()
		return
	end
	-- Not rebuilt while it's held, or while the picker is open: a new one would take the clicks meant for the picker
	local is_same = scroll_root and scroll_total == #rows and scroll_visible == lines_shown
	if not scroll_root or (not is_same and not grab_offset and not picker) then
		destroy_scrollbar()
		scroll_total, scroll_visible = #rows, lines_shown
		local height = lines_shown * LINE_HEIGHT
		build_scrollbar(LEFT + get_row_width() - SCROLLBAR_WIDTH, WIN_H - MESSAGES_BOTTOM - height, height)
	end
	-- Moved only when its place changes: every move marks the whole UI's positions for an update
	local travel = thumb.parent.size.h - thumb.size.h
	local y = travel * (1 - scrolled / (#rows - lines_shown))
	if thumb.shift.y ~= y then
		thumb:moveTo(nil, y)
		scroll_root:updatePos()
	end
end

-- Hooks ---------------------------------------------------------------------------------------------------------------

---Whether the mouse is over a part of the chat the input stays focused for
---@return boolean
local function is_mouse_on_chat()
	return picker ~= nil or is_mouse_over_element(input_row) or is_mouse_over_element(suggestion_root)
		or is_mouse_over_element(scroll_root)
		or is_mouse_over(LEFT, WIN_H - INPUT_BOTTOM, get_row_width(), INPUT_BOTTOM - 50)
end

---Whether another text field has the keys
---@return boolean
local function is_typing_elsewhere()
	for _, element in ipairs(UIKeyboardHandler) do
		if element ~= field and element.keyboard and not element.permanentListener then
			return true
		end
	end
	return false
end

local function on_pre_draw()
	if not is_enabled() then
		close_input()
		destroy_scrollbar()
		tab_bar.Update(false)
		return
	end
	if input_root and is_covered() then
		draft = field.textfieldstr[1]
		close_input()
	end
	if input_root then
		-- A click on something of the chat's own never gets to on_mouse_button_down
		if keep_focus or was_focused and is_over_chat and not is_typing_elsewhere() then
			focus_input()
		end
		keep_focus = false
		was_focused = field.keyboard == true
		is_over_chat = is_mouse_on_chat()
		update_suggestions()
	end
	update_scrollbar()
	update_hovered_run()
	-- With the HUD off the tabs are only there while typing
	local are_tabs_shown = not is_covered() and (input_root ~= nil or get_option("hud") ~= 0)
	tab_bar.Update(are_tabs_shown, LEFT, WIN_H - INPUT_BOTTOM + TAB_GAP)
end

---@param button integer
---@return integer?
local function on_mouse_button_down(button)
	if not is_enabled() then
		return
	end
	-- Any click takes the keys from the input, also the wheel's
	if was_focused and (button >= 4 or is_over_chat) then
		keep_focus = true
	end
	if button == 1 and hovered_run and hovered_run.link then
		text_layout.OpenLink(hovered_run)
		return 1
	end
	if (button ~= 4 and button ~= 5) or not input_root or picker or is_mouse_over_element(suggestion_root) then
		return
	end
	local height = math.min(#rows, lines_shown) * LINE_HEIGHT
	-- The scrollbar's own column too, or the game also takes the wheel there (camera, joint force)
	if #rows > lines_shown and is_mouse_over(0, WIN_H - MESSAGES_BOTTOM - height, LEFT + get_row_width(), height) then
		scroll_to(scrolled + (button == 4 and WHEEL_LINES or -WHEEL_LINES))
		return 1
	end
end

---@param text string
local function on_chat_open(text)
	open_input(text)
end

---Escape closes the picker or the suggestions first, then the chat
---@return integer?
local function on_chat_close()
	if not input_root or is_covered() or not field.keyboard then
		return
	end
	if picker then
		close_picker()
	elseif suggestion_root then
		close_suggestions()
		dismissed_text = field.textfieldstr[1]
	else
		close_input()
	end
	return 1
end

---The chat toggle key switches between a short and a long chat
---@param key integer
local function on_key_up(key)
	if key == get_option("chattoggle") and not TB_MENU_INPUT_ISACTIVE and is_enabled() and not is_covered() then
		lines_shown = lines_shown == LINES_SHORT and LINES_SHOWN or LINES_SHORT
		scroll_to(scrolled)
	end
end

---@param phase integer
local function on_draw2d_under(phase)
	if not is_enabled() then
		return
	end
	if phase == 0 then
		draw_messages()
	end
	tab_bar.Draw(phase)
end

local function on_draw2d()
	if scroll_root then
		UIElement.drawVisuals(SCROLL_GLOBAL_ID)
	end
	if input_root then
		UIElement.drawVisuals(INPUT_GLOBAL_ID)
	end
	if suggestion_root then
		UIElement.drawVisuals(SUGGESTIONS_GLOBAL_ID)
	end
	draw_emoji_name()
end

local function on_resolution_changed()
	if input_root then
		draft = field.textfieldstr[1]
		close_input()
	end
	destroy_scrollbar()
	reset_messages()
end

ChatManager.Listen(HOOK_SET, on_chat_event)
reset_messages()

add_hook("pre_draw", HOOK_SET, on_pre_draw)
add_hook("draw2d_under", HOOK_SET, on_draw2d_under)
add_hook("draw2d", HOOK_SET, on_draw2d)
add_hook("mouse_button_down", HOOK_SET, on_mouse_button_down)
add_hook("key_up", HOOK_SET, on_key_up)
add_hook("resolution_changed", HOOK_SET, on_resolution_changed)
add_hook("unload", HOOK_SET, function()
	close_input()
	destroy_scrollbar()
end)
add_hook("chat_close", HOOK_SET, on_chat_close)
-- Last: while a script listens to it, the client leaves the whole chat to it
add_hook("chat_open", HOOK_SET, on_chat_open)
