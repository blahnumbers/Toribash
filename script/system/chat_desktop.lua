require("system.chat_manager")
require("system.chat_desktop_tabs")
require("system.chat_text")
require("system.chat_emoji")
require("system.chat_suggestions")

if (ChatDesktop == nil) then
	---**Desktop chat class**
	---
	---Messages, tabs and sending are handled by `ChatManager`, this is only responsible for displaying them
	---
	---**Version 5.80**
	---* Initial release
	---@class ChatDesktop
	---@field MessagesElement UIElement? Displayed under the rest of UI
	---@field MainElement UIElement? Everything that's only displayed while the chat is open
	---@field InputHolder UIElement?
	---@field InputField UIElement?
	---@field ScrollBar UIElement?
	---@field SuggestionsHolder UIElement?
	---@field EmojiPicker UIElement?
	---@field Rows ChatTextRow[] All rows of the active tab
	---@field RowsOffset integer How many rows we're scrolled up by
	---@field HoveredRun ChatTextRun? Link or emoji under the cursor
	---@field TextStyle ChatTextStyle
	---@field Draft string Text to restore when the chat is opened again
	---@field HasFocus boolean
	---@field EnterPressed boolean
	---@field SuggestionsClock number? When to display suggestions
	---@field SuggestionsForced boolean Whether suggestions were requested with Tab
	ChatDesktop = {
		Globalid = 1021,
		MessagesGlobalid = 1022,
		HookName = "__tbDesktopChat",
		PosX = 8,
		Width = 540,
		MessagesBottom = 127,
		InputBottom = 82,
		InputHeight = 34,
		RowHeight = 18,
		MaxRows = 18,
		MaxRowsShort = 5,
		NumRows = 18,
		ScrollBarSize = 12,
		SuggestionHeight = 34,
		MaxSuggestions = 6,
		SuggestionsDelay = 0.5,
		Rows = {},
		RowsOffset = 0,
		TextStyle = { font = FONTS.SMALL, scale = 1, width = 0, emoji = 18, emojiY = 1 },
		Draft = "",
		HasFocus = false,
		EnterPressed = false,
		SuggestionsForced = false,
		ver = 5.80
	}
	ChatDesktop.__index = ChatDesktop
end

---Rows of every message we've displayed so far
---@type table<ChatLine, ChatTextRow[]>
local rowsCache = setmetatable({}, { __mode = "k" })

---@param x number
---@param y number
---@param w number
---@param h number
---@return boolean
function ChatDesktop.IsMouseOver(x, y, w, h)
	return MOUSE_X >= x and MOUSE_X <= x + w and MOUSE_Y >= y and MOUSE_Y <= y + h
end

---@param element UIElement?
---@return boolean
function ChatDesktop.IsMouseOverElement(element)
	return element ~= nil and ChatDesktop.IsMouseOver(element.pos.x, element.pos.y, element.size.w, element.size.h)
end

---Returns whether desktop chat is in use and isn't covered by a menu
---@return boolean
function ChatDesktop.IsAvailable()
	return get_option("legacychat") == 0 and TB_MENU_MAIN_ISOPEN ~= 1 and TB_MENU_SPECIAL_SCREEN_ISOPEN ~= 1
end

---@return boolean
function ChatDesktop:areMessagesShown()
	return #self.Rows > 0 and get_option("chat") ~= 0 and get_option("hud") ~= 0
end

---@param line ChatLine
---@return ChatTextRow[]
function ChatDesktop:getRows(line)
	if (rowsCache[line] == nil) then
		rowsCache[line] = ChatText.Layout(line, self.TextStyle)
	end
	return rowsCache[line]
end

---Reloads all messages of the active tab
function ChatDesktop:reloadRows()
	self.Rows = {}
	for _, line in ipairs(ChatManager.GetActiveLines()) do
		for _, row in ipairs(self:getRows(line)) do
			table.insert(self.Rows, row)
		end
	end
	self:scrollTo(0)
end

---Scrolls the chat and updates messages holder to fit visible rows
---@param offset integer
function ChatDesktop:scrollTo(offset)
	self.RowsOffset = math.max(0, math.min(#self.Rows - self.NumRows, offset))

	local height = math.min(#self.Rows, self.NumRows) * self.RowHeight
	self.MessagesElement.size.h = height + 9
	self.MessagesElement:moveTo(nil, WIN_H - self.MessagesBottom - height - 6)
	self:updateScrollBar()
end

---Matches scroll bar to the current chat position
function ChatDesktop:updateScrollBar()
	if (self.ScrollBar == nil) then
		return
	end
	local scrollHolder = self.ScrollBar.parent
	if (#self.Rows <= self.NumRows) then
		scrollHolder.parent:hide(true)
		return
	end
	scrollHolder.parent:show(true)

	local height = self.NumRows * self.RowHeight - 10
	scrollHolder:moveTo(nil, WIN_H - self.MessagesBottom - height - 5)
	scrollHolder.size.h = height
	self.ScrollBar.size.h = height * math.max(0.1, self.NumRows / #self.Rows)
	local progress = 1 - self.RowsOffset / (#self.Rows - self.NumRows)
	self.ScrollBar:moveTo(nil, (height - self.ScrollBar.size.h) * progress)
end

---Returns the first visible row and its position
---@return integer index
---@return number posY
---@return integer count
function ChatDesktop:getFirstRow()
	local count = math.min(#self.Rows, self.NumRows)
	return #self.Rows - count - self.RowsOffset + 1, self.MessagesElement.pos.y + 6, count
end

---Updates chat background color. Automatic is black behind light text and white behind dark text.
function ChatDesktop:updateBackground()
	local color = ChatText.GetOptionColor("chatbackgroundcolor")
	if (color == nil) then
		local textColor = ChatText.GetOptionColor("chattextcolor")
		local firstRow, _, count = self:getFirstRow()
		local lightness = 0
		for i = firstRow, firstRow + count - 1 do
			local rowColor = textColor or ChatText.GetColor(self.Rows[i])
			lightness = lightness + 0.2126 * rowColor[1] + 0.7152 * rowColor[2] + 0.0722 * rowColor[3]
		end
		color = lightness / count > 0.5 and UICOLORBLACK or UICOLORWHITE
	end
	self.MessagesElement.bgColor = { color[1], color[2], color[3], math.min(get_option("chatbackground"), 100) / 100 }
end

---Creates messages holder
function ChatDesktop:spawnMessages()
	self.MessagesElement = UIElement.new({
		globalid = self.MessagesGlobalid,
		pos = { self.PosX - 6, 0 },
		size = { self.TextStyle.width + 12, 0 },
		bgColor = { 1, 1, 1, 0 },
		shapeType = ROUNDED,
		rounded = 5
	})
	self.MessagesElement:addCustomDisplay(function() self:updateBackground() end, true)
	self.MessagesElement:addChild({}):addCustomDisplay(true, function()
		local textColor = ChatText.GetOptionColor("chattextcolor")
		local nameColor = ChatText.GetOptionColor("chatnamecolor")
		local hoveredLink = self.HoveredRun and self.HoveredRun.link
		local firstRow, posY, count = self:getFirstRow()
		for i = 0, count - 1 do
			local row = self.Rows[firstRow + i]
			ChatText.Draw(row, self.PosX, posY + i * self.RowHeight, self.TextStyle, ChatText.GetColor(row), 1, textColor, nameColor, hoveredLink)
		end
	end)
end

---Finds a link or an emoji under the cursor
function ChatDesktop:updateHoveredRun()
	self.HoveredRun = nil
	if (not self:areMessagesShown() or self.EmojiPicker ~= nil or ChatDesktop.IsMouseOverElement(self.SuggestionsHolder)) then
		return
	end
	local firstRow, posY, count = self:getFirstRow()
	local hoveredRow = math.floor((MOUSE_Y - posY) / self.RowHeight)
	if (MOUSE_X < self.PosX or hoveredRow < 0 or hoveredRow >= count) then
		return
	end
	local run = ChatText.GetRunAt(self.Rows[firstRow + hoveredRow], MOUSE_X - self.PosX)
	if (run ~= nil and (run.link or run.emoji)) then
		self.HoveredRun = run
	end
end

---Displays emoji code above the emoji under the cursor
function ChatDesktop:drawEmojiCode()
	local code = self.HoveredRun.emoji.code
	local _, posY = self:getFirstRow()
	local x = self.PosX + self.HoveredRun.x
	local y = posY + math.floor((MOUSE_Y - posY) / self.RowHeight) * self.RowHeight - 28
	set_color(unpack(TB_MENU_DEFAULT_DARKEST_COLOR))
	draw_quad(x, y, get_string_length(code, FONTS.SMALL) + 16, 24)
	set_color(1, 1, 1, 1)
	draw_text_angle_scale(code, x + 8, y + 3, 0, 1, FONTS.SMALL)
end

---Gives keyboard focus back to the input field
function ChatDesktop:focusInput()
	for _, v in ipairs(UIKeyboardHandler) do
		v.keyboard = v.permanentListener
	end
	self.InputField.keyboard = true
	self.InputField:enableMenuKeyboard()
	disable_camera_movement()
end

---Clicking on anything removes keyboard focus, make sure we keep it for clicks on the chat itself
function ChatDesktop:updateFocus()
	if (self.InputField.keyboard) then
		self.HasFocus = true
		return
	elseif (not self.HasFocus) then
		return
	end
	self.HasFocus = false
	for _, v in ipairs(UIKeyboardHandler) do
		if (v.keyboard and not v.permanentListener) then
			return
		end
	end
	-- Tabs are right below the input field
	local inputPos = self.InputHolder.pos
	if (self.EmojiPicker ~= nil or ChatDesktop.IsMouseOverElement(self.SuggestionsHolder) or ChatDesktop.IsMouseOverElement(self.ScrollBar.parent) or
		ChatDesktop.IsMouseOver(inputPos.x, inputPos.y, self.Width, self.InputHeight + 32)) then
		self:focusInput()
	end
end

---@param text string
---@param index integer? Cursor position, defaults to the end of the text
function ChatDesktop:setInputText(text, index)
	self.InputField.textfieldstr[1] = text
	self.InputField.textfieldindex = index or utf8.safe_len(text)
	self.InputField.textInputCustom()
end

---Returns input text and cursor position in bytes
---@return string
---@return integer
function ChatDesktop:getInputText()
	local text = self.InputField.textfieldstr[1]
	return text, #utf8.safe_sub(text, 0, self.InputField.textfieldindex)
end

---Requests new suggestions after user's done typing
function ChatDesktop:onInputChanged()
	-- Message length limit is in bytes, text field only checks the number of symbols
	local text = self.InputField.textfieldstr[1]
	while (#text > ChatManager.MaxLength) do
		text = utf8.safe_sub(text, 1, utf8.safe_len(text) - 1)
		self.InputField.textfieldstr[1] = text
		self.InputField.textfieldindex = math.min(self.InputField.textfieldindex, utf8.safe_len(text))
	end
	self:destroySuggestions()
	self.SuggestionsClock = UIElement.clock + self.SuggestionsDelay
	self.SuggestionsForced = false
end

---@param key integer
function ChatDesktop:onInputKey(key)
	if (key == 13 or key == 271) then -- enter
		self.EnterPressed = true
	elseif (key == 273 or key == 274) then -- arrow up / down
		self:setInputText(ChatManager.StepHistory(key == 273))
	elseif (key == 275 or key == 276) then -- arrow right / left
		self:onInputChanged()
	elseif (key == 9) then -- tab
		local text, cursor = self:getInputText()
		local completed, newCursor = ChatSuggestions.Complete(ChatSuggestions.Get(text, cursor, true), text, cursor)
		if (completed ~= nil and #completed <= ChatManager.MaxLength) then
			self:setInputText(completed, utf8.safe_len(completed:sub(1, newCursor)))
		end
		self:destroySuggestions()
		self.SuggestionsClock = 0
		self.SuggestionsForced = true
	end
end

---Creates chat input field
function ChatDesktop:spawnInput()
	self.InputHolder = self.MainElement:addChild({
		pos = { self.PosX, WIN_H - self.InputBottom - self.InputHeight },
		size = { self.Width, self.InputHeight },
		shapeType = ROUNDED,
		rounded = 4
	})
	local inputField = TBMenu:spawnTextField2(self.InputHolder, nil, nil, "Type a message...", {
		fontId = FONTS.SMALL,
		textAlign = LEFTMID,
		textColor = { 0.13, 0.13, 0.13, 1 },
		maxLength = ChatManager.MaxLength,
		inputType = KEYBOARD_INPUT.DEFAULT,
		returnKeyType = KEYBOARD_RETURN.SEND
	})
	self.InputField = inputField

	local inputBackground, inputOutline = inputField.parent, inputField.parent.parent
	inputBackground.bgColor = UICOLORWHITE
	inputBackground.hoverColor = UICOLORWHITE
	inputBackground.pressedColor = UICOLORWHITE
	inputOutline:addCustomDisplay(function()
		inputOutline.bgColor = inputField.keyboard and TB_MENU_DEFAULT_BG_COLOR or TB_MENU_DEFAULT_INACTIVE_COLOR
	end, true)
	inputField:moveTo(7)
	inputField.size.w = self.Width - self.InputHeight - 14
	inputField.size.h = inputField.size.h - 3

	-- By default text fields treat multiple symbols as autocorrection and replace the last word with them
	inputField.textInput = function(input) inputField:textfieldUpdate(input) end
	inputField:addInputCallback(function() self:onInputChanged() end)
	inputField:addKeyboardHandlers(function(key) self:onInputKey(key) end)
	inputField:addEnterAction(function()
		-- Enter key may have been pressed before we opened the chat
		if (self.EnterPressed) then
			local text = inputField.textfieldstr[1]
			self:close()
			ChatManager.Send(text)
		end
	end)

	local emojiButton = self.InputHolder:addChild({
		pos = { -self.InputHeight, 0 },
		size = { self.InputHeight, self.InputHeight },
		interactive = true,
		bgColor = { 1, 1, 1, 0 },
		hoverColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
		pressedColor = TB_MENU_DEFAULT_DARKEST_COLOR
	}, true)
	emojiButton:addChild({
		shift = { 5, 5 },
		bgImage = ChatEmoji.Folder .. ChatEmoji.Get(ChatEmoji.ButtonCode).file
	})
	emojiButton:addMouseUpHandler(function() self:spawnEmojiPicker() end)
end

function ChatDesktop:destroyEmojiPicker()
	if (self.EmojiPicker ~= nil) then
		self.EmojiPicker:kill()
		self.EmojiPicker = nil
	end
end

---Displays emoji picker above the input field
function ChatDesktop:spawnEmojiPicker()
	self:destroySuggestions()
	-- Fullscreen overlay so that clicking anywhere closes the picker
	self.EmojiPicker = self.MainElement:addChild({ interactive = true })
	self.EmojiPicker:addMouseUpHandler(function() self:destroyEmojiPicker() end)

	local width, height = ChatEmoji.GetPickerSize()
	local posX = math.max(8, self.PosX + self.Width - width)
	local posY = math.max(8, self.InputHolder.pos.y - height - 8)
	ChatEmoji.SpawnPicker(self.EmojiPicker, posX, posY, 1, function(emoji)
		local text, cursor = self:getInputText()
		if (#text + #emoji.code <= ChatManager.MaxLength) then
			self:setInputText(text:sub(1, cursor) .. emoji.code .. text:sub(cursor + 1), self.InputField.textfieldindex + #emoji.code)
		end
		self:destroyEmojiPicker()
	end, true)
end

function ChatDesktop:destroySuggestions()
	self.SuggestionsClock = nil
	if (self.SuggestionsHolder ~= nil) then
		self.SuggestionsHolder:kill()
		self.SuggestionsHolder = nil
	end
end

---Displays suggestions for the current input
function ChatDesktop:spawnSuggestions()
	self:destroySuggestions()
	local text, cursor = self:getInputText()
	local suggestions = ChatSuggestions.Get(text, cursor, self.SuggestionsForced)
	if (#suggestions == 0) then
		return
	end

	local elementHeight = self.SuggestionHeight
	local inputPos = self.InputHolder.pos
	local numVisible = math.max(1, math.min(#suggestions, self.MaxSuggestions, math.floor((inputPos.y - 16) / elementHeight)))
	local height = numVisible * elementHeight + 8
	self.SuggestionsHolder = self.MainElement:addChild({
		pos = { inputPos.x, inputPos.y - height },
		size = { self.Width, height },
		bgColor = TB_MENU_DEFAULT_BG_COLOR
	})
	local toReload, _, _, listingView, listingHolder = TBMenu:prepareScrollableList(self.SuggestionsHolder, 4, 4, self.ScrollBarSize, TB_MENU_DEFAULT_BG_COLOR)
	local listElements = {}
	for _, suggestion in ipairs(suggestions) do
		local suggestionHolder = listingHolder:addChild({
			pos = { 0, #listElements * elementHeight },
			size = { listingHolder.size.w, elementHeight }
		})
		table.insert(listElements, suggestionHolder)
		local suggestionButton = suggestionHolder:addChild({
			pos = { 6, 2 },
			size = { suggestionHolder.size.w - 6, elementHeight - 4 },
			interactive = true,
			bgColor = TB_MENU_DEFAULT_DARKER_COLOR,
			hoverColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
			pressedColor = TB_MENU_DEFAULT_BG_COLOR,
			shapeType = ROUNDED,
			rounded = 4
		})
		suggestionButton:addChild({ shift = { 10, 0 } }):addAdaptedText(true, suggestion.text, nil, nil, FONTS.SMALL, LEFTMID, 1, 1)
		suggestionButton:addMouseUpHandler(function()
			if (#suggestion.fill <= ChatManager.MaxLength) then
				self:setInputText(suggestion.fill)
			end
		end)
		suggestionHolder:hide()
	end

	---Regular lists rely on top and bottom bars to cover partially visible elements, we don't have the space for that. \
	---Only display elements that fit completely.
	---@param enabled UIElement[]
	listingView.reloadListElements = function(_, _, _, _, enabled)
		for i = #enabled, 1, -1 do
			enabled[i]:hide(true)
			table.remove(enabled, i)
		end
		local offset = -listingHolder.shift.y - listingHolder.size.h
		local first = math.floor(offset / elementHeight + 0.5)
		for i = first + 1, math.min(first + numVisible, #listElements) do
			listElements[i]:moveTo(0, (i - 1 - first) * elementHeight + offset)
			listElements[i]:show(true)
			table.insert(enabled, listElements[i])
		end
		toReload:reload()
	end
	local scrollBar = TBMenu:spawnScrollBar(listingHolder, #listElements, elementHeight)
	scrollBar:makeScrollBar(listingHolder, listElements, toReload)
	if (#suggestions <= numVisible) then
		scrollBar:hide(true)
	end
end

---Creates chat scroll bar. \
---Messages aren't UIElements so we can't use a regular scrollable list here.
function ChatDesktop:spawnScrollBar()
	local scrollBackground = self.MainElement:addChild({
		pos = { self.PosX + self.Width - self.ScrollBarSize, 0 },
		size = { self.ScrollBarSize, WIN_H }
	})
	local scrollHolder = scrollBackground:addChild({
		pos = { self.ScrollBarSize / 4, 0 },
		size = { self.ScrollBarSize / 2, 0 }
	})
	self.ScrollBar = scrollHolder:addChild({
		interactive = true,
		bgColor = { 0, 0, 0, 0.3 },
		hoverColor = { 0, 0, 0, 0.5 },
		pressedColor = { 1, 1, 1, 0.6 },
		shapeType = ROUNDED,
		rounded = 10
	})
	local grabOffset = 0
	self.ScrollBar:addMouseHandlers(function(_, _, y)
			grabOffset = y - self.ScrollBar.pos.y
		end, nil, function(_, y)
			if (self.ScrollBar.hoverState == BTN_DN) then
				local progress = (y - grabOffset - scrollHolder.pos.y) / (scrollHolder.size.h - self.ScrollBar.size.h)
				self:scrollTo(math.floor((1 - progress) * (#self.Rows - self.NumRows) + 0.5))
			end
		end)
	self:updateScrollBar()
end

---Opens the chat
---@param text string? Initial input text
function ChatDesktop:open(text)
	if (self.MainElement ~= nil) then
		self:focusInput()
		return
	elseif (not self.IsAvailable()) then
		return
	end
	self.MainElement = UIElement.new({ globalid = self.Globalid, pos = { 0, 0 }, size = { WIN_W, WIN_H } })
	self:spawnScrollBar()
	self:spawnInput()
	self:setInputText(text ~= nil and text ~= "" and text or self.Draft)
	self.Draft = ""
	self.EnterPressed = false
	self:focusInput()
end

---Closes the chat
---@param keepDraft boolean? Whether to restore current input text when the chat is opened again
function ChatDesktop:close(keepDraft)
	if (self.MainElement == nil) then
		return
	end
	self.Draft = keepDraft and self.InputField.textfieldstr[1] or ""
	if (self.InputField.keyboard) then
		enable_camera_movement()
	end
	self:destroySuggestions()
	self.MainElement:kill()
	self.MainElement, self.InputHolder, self.InputField, self.ScrollBar, self.EmojiPicker = nil, nil, nil, nil, nil
	self.HasFocus = false
	self:scrollTo(0)
end

---Rebuilds the chat for the current resolution
function ChatDesktop:reload()
	self:close(true)
	self.Width = math.max(80, math.min(540, WIN_W - 200))
	self.TextStyle.width = self.Width - self.ScrollBarSize
	rowsCache = setmetatable({}, { __mode = "k" })
	if (self.MessagesElement ~= nil) then
		self.MessagesElement:kill()
	end
	self:spawnMessages()
	self:reloadRows()
end

---Main update loop
function ChatDesktop:update()
	local isAvailable = self.IsAvailable()
	if (self.MainElement ~= nil) then
		if (not isAvailable) then
			self:close(true)
		else
			self:updateFocus()
			if (self.SuggestionsClock ~= nil and self.EmojiPicker == nil and UIElement.clock >= self.SuggestionsClock) then
				self:spawnSuggestions()
			end
		end
	end
	self:updateHoveredRun()
	ChatDesktopTabs:toggle(isAvailable and (self.MainElement ~= nil or get_option("hud") ~= 0))
end

---Handles mouse clicks that weren't used by UIElements
---@param button integer
---@return integer?
function ChatDesktop:onMouseDown(button)
	if (not self.IsAvailable()) then
		return
	end
	if (button == 1 and self.HoveredRun ~= nil and self.HoveredRun.link) then
		ChatText.OpenLink(self.HoveredRun)
		return 1
	elseif (self.MainElement ~= nil and (button == 4 or button == 5)) then
		if (self.HasFocus) then
			self:focusInput()
		end
		if (#self.Rows > self.NumRows and self.EmojiPicker == nil and not ChatDesktop.IsMouseOverElement(self.SuggestionsHolder) and
			ChatDesktop.IsMouseOver(0, self.MessagesElement.pos.y, self.PosX + self.Width, self.MessagesElement.size.h)) then
			self:scrollTo(self.RowsOffset + (button == 4 and 3 or -3))
			return 1
		end
	end
end

---Closes the topmost chat element
---@return integer?
function ChatDesktop:onEscape()
	if (self.MainElement == nil or not self.IsAvailable() or not self.InputField.keyboard) then
		return
	end
	if (self.EmojiPicker ~= nil) then
		self:destroyEmojiPicker()
	elseif (self.SuggestionsHolder ~= nil) then
		self:destroySuggestions()
	else
		self:close()
	end
	return 1
end

ChatManager.Listen(ChatDesktop.HookName, function(event, value)
	if (event == "message" and value.tab == ChatManager.ActiveTab) then
		local rows = ChatDesktop:getRows(value)
		for _, row in ipairs(rows) do
			table.insert(ChatDesktop.Rows, row)
		end
		-- Don't move the messages if we're scrolled up
		ChatDesktop:scrollTo(ChatDesktop.RowsOffset > 0 and ChatDesktop.RowsOffset + #rows or 0)
	elseif (event == "removed" and value.tab == ChatManager.ActiveTab) then
		while (ChatDesktop.Rows[1] ~= nil and ChatDesktop.Rows[1].line == value) do
			table.remove(ChatDesktop.Rows, 1)
		end
	elseif (event == "active" or event == "cleared") then
		ChatDesktop:reloadRows()
	end
end)
ChatDesktop:reload()

add_hook("resolution_changed", ChatDesktop.HookName, function() ChatDesktop:reload() end)
add_hook("pre_draw", ChatDesktop.HookName, function() ChatDesktop:update() end)
add_hook("draw2d_under", ChatDesktop.HookName, function(phase)
	if (get_option("legacychat") ~= 0) then
		return
	end
	if (phase == 0 and ChatDesktop:areMessagesShown()) then
		UIElement.drawVisuals(ChatDesktop.MessagesGlobalid)
	end
	ChatDesktopTabs:draw(phase)
end)
add_hook("draw2d", ChatDesktop.HookName, function()
	UIElement.drawVisuals(ChatDesktop.Globalid)
	if (ChatDesktop.HoveredRun ~= nil) then
		if (ChatDesktop.HoveredRun.link) then
			set_mouse_cursor(1)
		else
			ChatDesktop:drawEmojiCode()
		end
	end
end)
add_hook("mouse_button_down", ChatDesktop.HookName, function(button) return ChatDesktop:onMouseDown(button) end)
add_hook("key_up", ChatDesktop.HookName, function(key)
	if (key == get_option("chattoggle") and not TB_MENU_INPUT_ISACTIVE and ChatDesktop.IsAvailable()) then
		ChatDesktop.NumRows = ChatDesktop.NumRows == ChatDesktop.MaxRows and ChatDesktop.MaxRowsShort or ChatDesktop.MaxRows
		ChatDesktop:scrollTo(ChatDesktop.RowsOffset)
	end
end)
add_hook("chat_close", ChatDesktop.HookName, function() return ChatDesktop:onEscape() end)
-- Game stops displaying its own chat once this hook is set
add_hook("chat_open", ChatDesktop.HookName, function(text) ChatDesktop:open(text) end)
