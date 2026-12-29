---The chat of the touch interface: a panel that slides in, and the last messages over the fight
---Only the looks and the touches: what was said and which tabs there are is chat_manager.lua's (as of 5.80)

require("system.chat_manager")
local textLayout = require("system.chat_text")
local emojis = require("system.chat_emoji")
local suggestions = require("system.chat_suggestions")

local HOOK_SET = "__tbHudChat"
---Commands that don't work in the touch chat, which has its own buttons for tabs
local IGNORED_COMMANDS = { "addtab", "closetab" }

---@class TBHudChatView
---@field ListShift number[] Chat scroll bar posShift values
---@field ChatElementHeight number
---@field RequireListReload boolean
local view = {
	ListShift = { 0 },
	ChatElementHeight = 25,
	RequireListReload = false
}

---@type ChatTextStyle
local chatStyle = { font = FONTS.SMALL + 10, scale = 0.72, width = 0, emoji = 20, emojiY = 1 }
---@type ChatTextStyle
local miniStyle = { font = FONTS.SMALL + 10, scale = 0.55, width = 0, emoji = 16, emojiY = 1 }
local MINI_LINE_HEIGHT = 20

---How many rows each message takes in the chat, once it's there
---@type table<ChatLine, integer>
local rowCounts = setmetatable({}, { __mode = "k" })
---Each message's rows in the mini chat
---@type table<ChatLine, ChatTextRow[]>
local miniRows = setmetatable({}, { __mode = "k" })

---Adds our most common commands to device dictionary to make sure autocorrect doesn't make things annoying. \
---Command prefix should be omitted, iOS doesn't consider `/` to be a valid word symbol.
local function learnCommands()
	local commands = {
		"em",
		"sh",
		"sp", "spec",
		"jo",
		"rf",
		"sa",
		"dl",
		"rt",
		"pa", "pass", "passwd",
		"lm", "loadmod",
		"ls", "loadscript",
		"opt",
		"co",
		"rec",
		"lp", "loadplayer",
		"am",
		"sm",
		"dm",
		"echo", "ec",
		"setowner",
		"maxrake",
		"minbet",
		"betframes",
		"cancelbets",
		"fuke",
		"specall",
		"muteall", "unmuteall",
		"nudgeup", "nudgedown",
		"fspec", "fenter",
		"fjoin",
		"fknock",
		"enterfee",
		"afkpenalty",
		"decapprize",
		"dismemberprize",
		"op", "deop",
		"minbelt", "maxbelt",
		"queuejump",
		"maxclients",
		"realtimeghost",
		"motd",
		"desc",
		"modlist",
		"buynudge",
		"nudgeprice",
		"selfbet",
		"minsb",
		"stopbet",
		"clanvip",
		"viponly",
		"setafk"
	}
	for _, v in pairs(commands) do
		keyboard_learn_word(v)
	end
end

---Sets chat notification in case there are unread tabs
function TBHud:setChatNotification()
	local notifications = 0
	for _, tab in ipairs(ChatManager.Tabs) do
		if (tab.unread > 0) then
			notifications = notifications + 1
		end
	end
	if (notifications > 0) then
		self.ChatButtonHolderBadge:show(true)
		self.ChatButtonHolderBadge:addAdaptedText(tostring(notifications))
	else
		self.ChatButtonHolderBadge:hide(true)
	end
end

---Switches from the active chat tab to the specified one
---@param tab integer
function TBHud:switchChatTab(tab)
	ChatManager.SetActiveTab(tab)
end

---Shows the messages of the tab that was opened
function TBHud:onChatTabSwitched()
	self.ChatActiveTab = ChatManager.ActiveTab

	---We must preserve the original child table as it's being referenced by scrollable list code!
	---Clean it properly instead of just resetting it to a new empty table
	for i = #self.ChatHolderListing.child, 1, -1 do
		self.ChatHolderListing.child[i]:hide(true)
		table.remove(self.ChatHolderListing.child, i)
	end
	view.ListShift[1] = 0

	self:updateChatTabs()
	if (self.ChatHolder:isDisplayed()) then
		self:refreshChat()
	else
		self.RequiresChatRefresh = true
	end
end

---@class TBHudTabButton : UIElement
---@field outline UIElement
---@field legend UIElement

---Spawns a chat tab button for the specified tab id
---@param tab integer
---@return TBHudTabButton
function TBHud:spawnChatTabButton(tab)
	---@type TBHudTabButton
	---@diagnostic disable-next-line: assign-type-mismatch
	local tabButton = self.ChatTabHolder:addChild({
		pos = { 0, table.size(self.ChatTabItems) * self.ChatTabWidth },
		size = { SAFE_X + self.ChatTabWidth, self.ChatTabWidth },
		interactive = true,
		bgGradient = { UICOLORWHITE, { 1, 1, 1, 0 } },
		bgGradientMode = BODYPARTS.L_THIGH,
		imageColor = UICOLORWHITE,
		imageHoverColor = TB_MENU_DEFAULT_BG_COLOR_TRANS,
		imagePressedColor = TB_MENU_DEFAULT_BG_COLOR_TRANS
	})
	local tabButtonOutline = tabButton:addChild({
		pos = { SAFE_X + 5, 5 },
		size = { tabButton.size.h - 10, tabButton.size.h - 10 },
		bgColor = UICOLORWHITE,
		shapeType = ROUNDED,
		rounded = self.ChatTabWidth
	})
	local tabPlayerHeadHolder = tabButton:addChild({
		pos = { SAFE_X + 5, 5 },
		size = { tabButton.size.h - 10, tabButton.size.h - 10 }
	})
	local tabName = get_chat_tab_name(tab)
	if (ChatManager.GetTab(tab).isGlobal) then
		tabPlayerHeadHolder:addChild({
			bgImage = "../textures/menu/general/buttons/chat.tga",
			imageColor = TB_MENU_DEFAULT_BG_COLOR
		})
	else
		tabName = PlayerInfo.Get(tabName).username
		TBMenu:showPlayerHeadAvatar(tabPlayerHeadHolder, tabName)
	end

	local tabLegend = tabButton:addChild({
		pos = { SAFE_X + self.ChatTabWidth, 0 },
		size = { self.ChatTabWidth * 3, self.ChatTabWidth }
	})
	tabLegend:addAdaptedText(tabName, nil, nil, 4, LEFTMID, 1, 1)
	local tabCloseButton = tabLegend:addChild({
		pos = { tabLegend.size.w + self.ChatTabWidth * 0.25, self.ChatTabWidth * 0.05 },
		size = { self.ChatTabWidth * 0.7, self.ChatTabWidth * 0.7 },
		interactive = true,
		bgColor = TB_MENU_DEFAULT_INACTIVE_COLOR_DARK,
		hoverColor = UICOLORRED,
		pressedColor = UICOLORRED,
		shapeType = ROUNDED,
		rounded = self.ChatTabWidth * 0.2
	})
	tabCloseButton:addChild({
		shift = { 5, 5 },
		bgImage = "../textures/menu/general/buttons/crosswhite.tga"
	})
	tabCloseButton:addMouseUpHandler(function()
		ChatManager.CloseTab(tab)
	end)

	tabButton.outline = tabButtonOutline
	tabButton.legend = tabLegend

	if (self.ChatTabItems.extendButton.__extendState) then
		tabButton.size.w = self.ChatTabItems[0].size.w
		tabButton.outline.size.w = tabButton.size.w - 10
	else
		tabLegend:hide(true)
	end

	tabButton:addMouseUpHandler(function()
			self:switchChatTab(tab)
		end)

	if (self.ChatTabItems[tab] ~= nil) then
		self.ChatTabItems[tab]:kill()
	end
	self.ChatTabItems[tab] = tabButton
	return tabButton
end

---Destroys chat tab button and its messages
---@param tab integer
function TBHud:destroyChatTabButton(tab)
	if (self.ChatTabItems[tab] == nil) then return end

	self.ChatTabItems[tab]:kill()
	self.ChatTabItems[tab] = nil
	self:clearChatTab(tab)
end

---Removes everything a tab shows
---@param tab integer
function TBHud:clearChatTab(tab)
	local items = self.ChatHolderItems[tab] or {}
	self.ChatHolderItems[tab] = nil
	for i = #self.ChatHolderListing.child, 1, -1 do
		if (tab == self.ChatActiveTab) then
			table.remove(self.ChatHolderListing.child, i)
		end
	end
	for _, v in ipairs(items) do
		v:kill()
	end
end

---Adds and removes tab buttons to match the open tabs, and colors them
function TBHud:updateChatTabs()
	local closed = {}
	for i in pairs(self.ChatTabItems) do
		if (type(i) == "number" and i > 0 and ChatManager.GetTab(i) == nil) then
			table.insert(closed, i)
		end
	end
	for _, i in ipairs(closed) do
		self:destroyChatTabButton(i)
	end
	local position = 2
	for _, tab in ipairs(ChatManager.Tabs) do
		if (self.ChatTabItems[tab.id] ~= nil and tab.id > 0 and self.ChatTabItems[tab.id].name ~= tab.name) then
			self:destroyChatTabButton(tab.id)
		end
		if (self.ChatTabItems[tab.id] == nil) then
			local button = self:spawnChatTabButton(tab.id)
			button.name = tab.name
			if (not self.ChatHolder:isDisplayed()) then
				button:hide()
			end
			if (self.__waitingWhisper and tab.id > 0) then
				self.__waitingWhisper = false
				self:switchChatTab(tab.id)
			end
		end
		local button = self.ChatTabItems[tab.id]
		if (tab.id > 0) then
			button:moveTo(nil, self.ChatTabWidth * position)
			position = position + 1
		end
		button.imageColor = table.clone(tab.id == ChatManager.ActiveTab and TB_MENU_DEFAULT_BG_COLOR_TRANS
			or tab.unread > 0 and TB_MENU_DEFAULT_ORANGE or UICOLORWHITE)
	end
	self:setChatNotification()
end

---Initializes chat and its elements
function TBHud:initChat()
	if (self.ChatHolderItems ~= nil) then return end

	rowCounts, miniRows = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
	view.ListShift[1] = 0

	---@type UIElement[][]
	self.ChatHolderItems = { }
	---@type TBHudTabButton[]
	self.ChatTabItems = { }

	local chatMainHolder = self.ChatHolder:addChild({
		pos = { 0, -self.ChatSize.h },
		size = { self.ChatSize.w + SAFE_X, self.ChatSize.h },
		bgColor = table.clone(UICOLORWHITE),
		uiColor = TB_MENU_DEFAULT_DARKEST_COLOR,
		interactive = true
	})
	chatMainHolder.bgColor[4] = 0.7

	local chatMessagesHolder = chatMainHolder:addChild({
		pos = { SAFE_X + self.ChatTabWidth, 0 },
		size = { chatMainHolder.size.w - SAFE_X - self.ChatTabWidth, chatMainHolder.size.h }
	})
	local toReload, topBar, botBar, _, listingHolder = TBMenu:prepareScrollableList(chatMessagesHolder, 1, 50 + math.max(SAFE_Y, 30), 16, { 0, 0, 0, 0 })

	self.ChatTabHolder = chatMainHolder:addChild({
		pos = { 0, math.max(SAFE_Y, 30) },
		size = { self.ChatTabWidth + SAFE_X, chatMainHolder.size.h - math.max(SAFE_Y, 30) * 2 },
		uiColor = table.clone(TB_MENU_DEFAULT_DARKER_COLOR)
	})
	local extendTabsButton = self.ChatTabHolder:addChild({
		pos = { 0, 0 },
		size = { self.ChatTabWidth + SAFE_X, self.ChatTabWidth },
		interactive = true,
		bgColor = TB_MENU_DEFAULT_BG_COLOR,
		hoverColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
		pressedColor = TB_MENU_DEFAULT_LIGHTER_COLOR
	})
	extendTabsButton:addCustomDisplay(true, function()
			set_color(unpack(extendTabsButton:getButtonColor()))
			draw_quad(extendTabsButton.pos.x, extendTabsButton.pos.y, extendTabsButton.size.w - 10, extendTabsButton.size.h)
			draw_disk(extendTabsButton.pos.x + extendTabsButton.size.w - 10, extendTabsButton.pos.y + 10, 0, 10, 0, 1, 90, 90, 0)
			draw_disk(extendTabsButton.pos.x + extendTabsButton.size.w - 10, extendTabsButton.pos.y + extendTabsButton.size.h - 10, 0, 10, 0, 1, 0, 90, 0)
			draw_quad(extendTabsButton.pos.x + extendTabsButton.size.w - 10, extendTabsButton.pos.y + 10, 10, extendTabsButton.size.h - 20)
		end)
	local extendTabsButtonImage = extendTabsButton:addChild({
		pos = { SAFE_X + self.ChatTabWidth / 4, 0 },
		size = { self.ChatTabWidth / 2, self.ChatTabWidth },
		bgImage = "../textures/menu/general/buttons/arrowright.tga"
	})
	extendTabsButton.__extendState = false
	extendTabsButton:addMouseUpHandler(function()
			local targetWidth = SAFE_X + self.ChatTabWidth
			extendTabsButton.__extendState = not extendTabsButton.__extendState
			if (extendTabsButton.__extendState) then
				table.insert(topBar.child, self.ChatTabHolder)
				extendTabsButtonImage:updateImage("../textures/menu/general/buttons/arrowleft.tga")
				targetWidth = SAFE_X + self.ChatTabWidth * 5
			else
				for i, v in pairs(topBar.child) do
					if (v == self.ChatTabHolder) then
						table.remove(topBar.child, i)
						break
					end
				end
				extendTabsButtonImage:updateImage("../textures/menu/general/buttons/arrowright.tga")
			end

			local spawnClock = UIElement.clock
			extendTabsButtonImage:addCustomDisplay(function()
					local ratio = (UIElement.clock - spawnClock) * 3
					for i, v in pairs(self.ChatTabItems) do
						if (type(i) == "number") then
							v.size.w = UITween.SineFrameTween(v.size.w, targetWidth, ratio)
							v.outline.size.w = v.size.w - SAFE_X - 10
							if (extendTabsButton.__extendState) then
								v.legend.uiColor[4] = math.max(0.01, ratio)
							end
						end
					end
					if (ratio >= 1) then
						extendTabsButtonImage:addCustomDisplay(function() end)
					end
				end)
			for i, v in pairs(self.ChatTabItems) do
				if (type(i) == "number") then
					v:reload()
					v.legend:setVisible(extendTabsButton.__extendState, true)
				end
			end
		end)
	self.ChatTabItems.extendButton = extendTabsButton

	local roomTabButton = self.ChatTabHolder:addChild({
		pos = { 0, self.ChatTabWidth },
		size = { self.ChatTabWidth + SAFE_X, self.ChatTabWidth },
		interactive = true,
		bgGradient = { UICOLORWHITE, { 1, 1, 1, 0 } },
		bgGradientMode = BODYPARTS.L_THIGH,
		imageColor = TB_MENU_DEFAULT_BG_COLOR_TRANS,
		imageHoverColor = TB_MENU_DEFAULT_BG_COLOR_TRANS,
		imagePressedColor = TB_MENU_DEFAULT_BG_COLOR_TRANS
	})
	local roomTabButtonOutline = roomTabButton:addChild({
		pos = { SAFE_X + 5, 5 },
		size = { roomTabButton.size.h - 10, roomTabButton.size.h - 10 },
		bgColor = UICOLORWHITE,
		shapeType = ROUNDED,
		rounded = self.ChatTabWidth
	})
	roomTabButton:addChild({
		pos = { SAFE_X + 10, 10 },
		size = { roomTabButton.size.h - 20, roomTabButton.size.h - 20 },
		bgImage = TB_MENU_FRIENDS_BUTTON,
		imageColor = TB_MENU_DEFAULT_BG_COLOR
	})
	local tabLegend = roomTabButton:addChild({
		pos = { SAFE_X + self.ChatTabWidth, 0 },
		size = { self.ChatTabWidth * 3, self.ChatTabWidth }
	})
	tabLegend:addAdaptedText("Room Chat", nil, nil, 4, LEFTMID, 1)
	tabLegend:hide(true)
	roomTabButton.outline = roomTabButtonOutline
	roomTabButton.legend = tabLegend
	roomTabButton:addMouseUpHandler(function()
			self:switchChatTab(0)
		end)
	self.ChatTabItems[0] = roomTabButton

	local botBarGradient = botBar:addChild({
		pos = { -botBar.size.w - self.ChatTabWidth - SAFE_X, -botBar.size.h - 5 },
		size = { botBar.size.w + self.ChatTabWidth + SAFE_X, 10 },
		bgGradient = { UICOLORWHITE, { 1, 1, 1, 0 } }
	})
	local botBarBackdrop = botBar:addChild({
		pos = { botBarGradient.shift.x, 5 },
		size = { botBarGradient.size.w, botBar.size.h - 5 },
		bgColor = UICOLORWHITE
	})
	local chatInputHolder = botBar:addChild({
		pos = { 20, botBar.size.h - 40 - math.max(SAFE_Y, 30) },
		size = { botBar.size.w - 40, 40 },
		shapeType = ROUNDED,
		rounded = 4,
		uiColor = UICOLORWHITE,
		bgColor = TB_MENU_DEFAULT_DARKEST_COLOR
	})
	local chatInputField = TBMenu:spawnTextField2(chatInputHolder, { x = 35, w = chatInputHolder.size.w - 160 }, nil, nil, {
		fontId = FONTS.SMALL + 10,
		textAlign = LEFTMID,
		textScale = 0.75,
		textColor = table.clone(UICOLORWHITE),
		keepFocusOnHide = true,
		darkerMode = true,
		returnKeyType = KEYBOARD_RETURN.SEND,
		inputType = KEYBOARD_INPUT.DEFAULT --Make sure we allow language switching!
	})
	local emojiPicker = nil
	local closeEmojiPicker = function()
		if (emojiPicker ~= nil) then
			emojiPicker:kill()
			emojiPicker = nil
		end
	end
	---Keeps the device keyboard up after something other than the input was touched
	---@param override ?boolean
	local regainFocus = function(override)
		if (override or chatInputField.menuKeyboardId ~= nil) then
			chatInputField.keyboard = true
			disable_camera_movement()
			chatInputField.btnDown()
		end
	end
	---@param text string
	---@param index ?integer Where the cursor goes, the end by default
	local setInputText = function(text, index)
		chatInputField.textfieldstr[1] = text
		chatInputField.textfieldindex = index or utf8.safe_len(text)
		set_menu_keyboard_context(text, chatInputField.textfieldindex)
		chatInputField.textInputCustom()
	end
	self.ChatHolder.destroySuggestions = function()
		if (chatInputField.suggestionsDropdown ~= nil) then
			chatInputField.suggestionsDropdown.selectedElement:kill()
			chatInputField.suggestionsDropdown:kill()
			chatInputField.suggestionsDropdown = nil
		end
	end
	chatInputField:addInputCallback(function()
			self.ChatHolder.destroySuggestions()
			closeEmojiPicker()

			local text = ChatManager.TrimText(chatInputField.textfieldstr[1])
			chatInputField.textfieldstr[1] = text
			chatInputField.textfieldindex = math.min(chatInputField.textfieldindex, utf8.safe_len(text))
			local isCommand = text:sub(1, 1) == "/"
			-- Words the device suggests get in the way of commands
			set_menu_keyboard(chatInputField.inputType, not isCommand, chatInputField.returnKeyType)
			if (not isCommand) then
				return
			end

			local dropdownList = {}
			for _, suggestion in ipairs(suggestions.Get(text, #text)) do
				table.insert(dropdownList, {
					text = suggestion.text,
					action = function()
						setInputText(suggestion.fill)
						if (suggestion.submit) then
							chatInputField.enteraction()
						end
					end,
					preAction = function()
						regainFocus(true)
					end
				})
			end
			if (#dropdownList == 0) then
				return
			end

			chatInputField.suggestionsDropdown = TBMenu:spawnDropdown(chatInputHolder, dropdownList, chatInputField.size.h, WIN_H / 3, { text = '' }, nil, { scale = 0.65, fontid = 4, uppercase = false, alignment = LEFTMID }, true, true, true)
			chatInputField.suggestionsDropdown.uiColor = UICOLORWHITE
			chatInputField.suggestionsDropdown.selectedElement:hide(true)
			chatInputField.suggestionsDropdown.selectedElement.btnUp()
			if (chatInputField.suggestionsDropdown.listHolder ~= nil) then
				local suggestionsListView = chatInputField.suggestionsDropdown.listHolder.parent
				local mouseDown = suggestionsListView.btnDown
				local mouseMove = suggestionsListView.btnHover
				suggestionsListView.btnDown = function(...) mouseDown(...) regainFocus() end
				suggestionsListView.mouseHover = function(...) mouseMove(...) regainFocus() end
			end
		end)
	chatInputField:addKeyboardHandlers(function(key)
			if (key == 273 or key == 274) then -- arrow up or down
				setInputText(ChatManager.StepHistory(key == 273))
				self.ChatHolder.destroySuggestions()
			end
		end)
	chatInputField:addEnterAction(function()
			local text = chatInputField.textfieldstr[1]
			if (text == "") then return end

			chatInputField:clearTextfield()
			self.ChatHolder.destroySuggestions()
			closeEmojiPicker()

			local command = text:match("^/(%w+)")
			if (command == nil or not in_array(command, IGNORED_COMMANDS)) then
				ChatManager.Send(text)
			end
		end)
	self.ChatHolder.closeEmojiPicker = closeEmojiPicker
	local chatMessagePrevious = chatInputHolder:addChild({
		pos = { 0, 0 },
		size = { chatInputField.parent.parent.shift.x, chatInputHolder.size.h },
		interactive = true,
		bgColor = TB_MENU_DEFAULT_BG_COLOR,
		hoverColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
		pressedColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
	}, true)
	chatMessagePrevious:addChild({
		shift = { chatMessagePrevious.size.w / 2 - (chatMessagePrevious.size.h - 4) / 4, 2 },
		bgImage = "../textures/menu/general/buttons/arrowleft.tga"
	})
	chatMessagePrevious:addMouseUpHandler(function()
		---Simulate key up press
		chatInputField.keyDownCustom(273)
	end)
	local emojiButton = chatInputHolder:addChild({
		pos = { chatInputField.parent.parent.shift.x + chatInputField.parent.parent.size.w, 0 },
		size = { chatInputHolder.size.h, chatInputHolder.size.h },
		interactive = true,
		bgColor = TB_MENU_DEFAULT_BG_COLOR,
		hoverColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
		pressedColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
	})
	emojiButton:addChild({
		shift = { 6, 6 },
		bgImage = emojis.Folder .. emojis.Get(emojis.ButtonCode).file
	})
	emojiButton:addMouseUpHandler(function()
		self.ChatHolder.destroySuggestions()
		if (emojiPicker ~= nil) then
			closeEmojiPicker()
			return
		end
		local width, height = emojis.GetPickerSize()
		-- As large as fits: fingers need more room than a mouse
		local scale = math.min(1.5, (chatInputHolder.pos.y - 16) / height, chatInputHolder.size.w / width)
		emojiPicker = emojis.SpawnPicker(chatInputHolder, chatInputHolder.size.w - width * scale, -chatInputHolder.size.h - height * scale - 8, scale, function(emoji)
			local text, index = chatInputField.textfieldstr[1], chatInputField.textfieldindex
			setInputText(utf8.safe_sub(text, 0, index) .. emoji.code .. utf8.safe_sub(text, index + 1), index + #emoji.code)
			closeEmojiPicker()
			regainFocus(true)
		end)
	end)
	local submitShift = emojiButton.shift.x + emojiButton.size.w
	local chatInputSubmit = chatInputHolder:addChild({
		pos = { submitShift, 0 },
		size = { chatInputHolder.size.w - submitShift, chatInputHolder.size.h },
		interactive = true,
		bgColor = TB_MENU_DEFAULT_BG_COLOR,
		hoverColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
		pressedColor = TB_MENU_DEFAULT_LIGHTER_COLOR
	}, true)
	chatInputSubmit:addChild({ shift = { 10, 3 }}):addAdaptedText(TB_MENU_LOCALIZED.BUTTONSEND)
	chatInputSubmit:addMouseUpHandler(chatInputField.enteraction)

	self.ChatHolderToReload = toReload
	self.ChatHolderListing = listingHolder
	self.ChatHolderTopBar = topBar
end

function TBHud:scrollChatIntoPosition()
	if (view.ListShift[1] == 0) then
		self.ChatHolderScrollBar:moveTo(nil, self.ChatHolderScrollBar.parent.size.h - self.ChatHolderScrollBar.size.h)
		self.ChatHolderListing:moveTo(nil, -#self.ChatHolderItems[self.ChatActiveTab] * view.ChatElementHeight)
		self.ChatHolderScrollBar.listReload()
	else
		local scrollProgress = -(self.ChatHolderListing.size.h + self.ChatHolderListing.shift.y) / (#self.ChatHolderItems[self.ChatActiveTab] * view.ChatElementHeight - self.ChatHolderListing.size.h)
		self.ChatHolderScrollBar:moveTo(nil, (self.ChatHolderScrollBar.parent.size.h - self.ChatHolderScrollBar.size.h) * scrollProgress)
		if (view.RequireListReload) then
			self.ChatHolderScrollBar.listReload()
		end
	end
	view.RequireListReload = false
end

---Adds the line that shows where the new messages start
---@param holderItems UIElement[]
---@param listingHolder UIElement
local function addNewMessageMark(holderItems, listingHolder)
	local newMessageMark = listingHolder:addChild({
		pos = { 16, #holderItems * view.ChatElementHeight },
		size = { listingHolder.size.w - 32, view.ChatElementHeight },
		uiColor = UICOLORWHITE
	})
	local halfHeight = newMessageMark.size.h / 2
	local quadOffset = newMessageMark.size.h * 0.066
	newMessageMark:addCustomDisplay(true, function()
			local lineY = newMessageMark.pos.y + halfHeight
			set_color(unpack(TB_MENU_DEFAULT_BG_COLOR))
			draw_line(newMessageMark.pos.x, lineY, newMessageMark.pos.x + newMessageMark.size.w - 80, lineY, 2)
			draw_disk(newMessageMark.pos.x + newMessageMark.size.w - 80 - newMessageMark.size.h / 4, lineY, 0, halfHeight, 3, 1, 30, 360, 0)
			draw_quad(newMessageMark.pos.x + newMessageMark.size.w - 80, newMessageMark.pos.y + quadOffset, 70.2, newMessageMark.size.h - quadOffset * 2)
			draw_disk(newMessageMark.pos.x + newMessageMark.size.w - 10, newMessageMark.pos.y + quadOffset + 10, 0, 10, 0, 1, 90, 90, 0)
			draw_disk(newMessageMark.pos.x + newMessageMark.size.w - 10, newMessageMark.pos.y + newMessageMark.size.h - quadOffset - 10, 0, 10, 0, 1, 0, 90, 0)
			draw_quad(newMessageMark.pos.x + newMessageMark.size.w - 10, newMessageMark.pos.y + quadOffset + 9.8, 10, newMessageMark.size.h - 19.6 - quadOffset * 2)
		end)
	newMessageMark.isNewMessageMark = true
	table.insert(holderItems, newMessageMark)

	newMessageMark:addChild({
		pos = { -80, 6 },
		size = { 70, newMessageMark.size.h - 12 }
	}):addAdaptedText(true, utf8.upper(TB_MENU_LOCALIZED.WORDNEW), nil, nil, FONTS.LMEDIUM)
end

---Reloads chat display
function TBHud:refreshChat()
	if (self.ChatHolderItems == nil) then return end
	if (self.ChatHolderItems[self.ChatActiveTab] == nil) then
		self.ChatHolderItems[self.ChatActiveTab] = { }
	end
	local holderItems = self.ChatHolderItems[self.ChatActiveTab]
	local listingHolder = self.ChatHolderListing

	if (-listingHolder.shift.y >= #holderItems * view.ChatElementHeight) then
		view.ListShift[1] = 0
	end

	local tabWasSwitched = #listingHolder.child == 0 and #holderItems > 0
	if (tabWasSwitched) then
		local offsetIdx = -1
		for i = #holderItems, 1, -1 do
			---@diagnostic disable-next-line: undefined-field
			if (holderItems[i].isNewMessageMark) then
				offsetIdx = i
				holderItems[i]:kill()
				table.remove(holderItems, i)
				holderItems.hasNewMessageMark = nil
			else
				if (tabWasSwitched) then
					table.insert(listingHolder.child, 1, holderItems[i])
				end
			end
		end
		if (offsetIdx >= 0) then
			for i = offsetIdx, #holderItems do
				holderItems[i].shift.y = holderItems[i].shift.y - view.ChatElementHeight
			end
		end
	end

	chatStyle.width = listingHolder.size.w - 32
	for _, message in ipairs(ChatManager.GetActiveLines()) do
		if (rowCounts[message] == nil) then
			if (tabWasSwitched) then
				tabWasSwitched = false
				holderItems.hasNewMessageMark = true
				addNewMessageMark(holderItems, listingHolder)
			end
			local rows = textLayout.Layout(message, chatStyle)
			rowCounts[message] = #rows
			for _, row in ipairs(rows) do
				local chatMessage = listingHolder:addChild({
					pos = { 16, #holderItems * view.ChatElementHeight },
					size = { listingHolder.size.w - 32, view.ChatElementHeight }
				})
				chatMessage:addCustomDisplay(true, function()
					textLayout.Draw(row, chatMessage.pos.x, chatMessage.pos.y, chatStyle, TB_MENU_DEFAULT_DARKEST_COLOR)
				end)
				table.insert(holderItems, chatMessage)
				if (self.ChatHolderScrollBar ~= nil and self.ChatHolderScrollBar:isDisplayed()) then
					chatMessage:hide(true)
				end
			end
		end
	end

	if (#holderItems * view.ChatElementHeight > listingHolder.size.h) then
		if (self.ChatHolderScrollBar == nil) then
			for _, v in ipairs(holderItems) do
				v:hide(true)
			end

			-- Don't forget to move listing holder back in place
			listingHolder:moveTo(nil, self.ChatHolderTopBar.size.w)
			self.ChatHolderScrollBar = TBMenu:spawnScrollBar(listingHolder, #holderItems, view.ChatElementHeight)
			self.ChatHolderScrollBar.bgColor = table.clone(TB_MENU_DEFAULT_INACTIVE_COLOR)
			self.ChatHolderScrollBar:makeScrollBar(listingHolder, listingHolder.child, self.ChatHolderToReload, view.ListShift)
		else
			if (not self.ChatHolderScrollBar:isDisplayed()) then
				self.ChatHolderScrollBar:show(true)
			end
			self.ChatHolderScrollBar.size.h = math.max(0.1, math.min(1, (listingHolder.size.h) / (#holderItems * view.ChatElementHeight) or listingHolder.size.h)) * self.ChatHolderScrollBar.parent.size.h
		end

		self:scrollChatIntoPosition()
	else
		if (self.ChatHolderScrollBar ~= nil and self.ChatHolderScrollBar:isDisplayed()) then
			self.ChatHolderScrollBar:hide(true)
		end
		for _, v in ipairs(holderItems) do
			v:show(true)
		end
		listingHolder:moveTo(nil, listingHolder.parent.size.h - view.ChatElementHeight * #holderItems)
	end

	self.RequiresChatRefresh = false
end

function TBHud:toggleChat(state)
	if (state == true) then
		self.ChatHolder:show(true)
		if (self.RequiresChatRefresh) then
			self:refreshChat()
		end
		self:updateChatTabs()
	elseif (self.ChatTabItems.extendButton ~= nil and self.ChatTabItems.extendButton.__extendState == true) then
		self.ChatTabItems.extendButton.btnUp()
	end

	local clock = UIElement.clock
	self.ChatHolder:addCustomDisplay(true, function()
		local tweenValue = (UIElement.clock - clock) * 6
		if (state) then
			self.ChatHolder:moveTo(nil, UITween.SineFrameTween(self.ChatHolder.pos.y, 0, tweenValue))
		else
			self.ChatHolder:moveTo(nil, UITween.SineFrameTween(self.ChatHolder.pos.y, self.ChatHolder.size.h, tweenValue))
			---@diagnostic disable-next-line: undefined-field
			self.ChatHolder.destroySuggestions()
			self.ChatHolder.closeEmojiPicker()
		end

		if (tweenValue >= 1) then
			if (state == false) then
				self.ChatHolder:hide(true)
			else
				self.ChatHolder:addCustomDisplay(true, function() end)
			end
		end
	end)
end

---Removes the rows of a message that was dropped to make room
---@param message ChatLine
function TBHud:removeChatMessage(message)
	local items = self.ChatHolderItems[message.tab]
	local remaining = rowCounts[message] or 0
	if (items == nil or remaining == 0) then return end

	local removed = 0
	while (remaining > 0 and items[1] ~= nil) do
		local item = table.remove(items, 1)
		---@diagnostic disable-next-line: undefined-field
		if (item.isNewMessageMark) then
			items.hasNewMessageMark = nil
		else
			remaining = remaining - 1
		end
		if (item == self.ChatHolderListing.child[1]) then
			table.remove(self.ChatHolderListing.child, 1)
		end
		item:kill()
		removed = removed + 1
	end
	for _, v in ipairs(items) do
		v:moveTo(nil, -view.ChatElementHeight * removed, true)
	end
	view.RequireListReload = true
end

---Spawns mini chat holder
function TBHud:spawnMiniChat()
	if (self.ChatMiniHolder ~= nil) then
		self.ChatMiniHolder:kill()
	end
	self.ChatMiniHolder = self.MainElement:addChild({
		pos = { self.DefaultSmallerButtonSize * 3, 0 },
		size = { self.ChatSize.w * 0.75, WIN_H - self.DefaultButtonSize * 0.35 }
	})
	miniStyle.width = self.ChatMiniHolder.size.w

	self.ChatMiniHolder:addCustomDisplay(function()
			if (self.ChatHolder:isDisplayed() or self.CameraJoystickFreeHolder.child[1]:isDisplayed()) then return end
			local messages = ChatManager.GetActiveLines()
			local y = self.ChatMiniHolder.pos.y + self.ChatMiniHolder.size.h
			local rowsLeft = self.ChatMiniMaxMessages
			for i = #messages, 1, -1 do
				local message = messages[i]
				local timeLeft = message.clock + self.ChatMiniDisplayPeriod - UIElement.clock
				if (timeLeft <= 0) then return end
				local opacity = UITween.SineEaseOut((timeLeft - 1) / 3)
				miniRows[message] = miniRows[message] or textLayout.Layout(message, miniStyle)
				local rows = miniRows[message]
				for j = #rows, 1, -1 do
					y = y - MINI_LINE_HEIGHT
					textLayout.Draw(rows[j], self.ChatMiniHolder.pos.x, y, miniStyle, TB_MENU_DEFAULT_DARKEST_COLOR, opacity)
					rowsLeft = rowsLeft - 1
					if (rowsLeft == 0) then return end
				end
			end
		end)
end

function TBHud:spawnChat()
	if (self.MainElement == nil) then return end

	set_option("chat", 0)
	if (self.ChatHolder ~= nil) then
		self.ChatHolder:kill()
	end
	self.ChatHolder = self.MainElement:addChild({
		pos = { 0, self.MainElement.size.h },
		size = { self.MainElement.size.w, self.MainElement.size.h },
		interactive = true
	})
	self.ChatHolder:addMouseUpHandler(function() self:toggleChat(false) end)
	self:initChat()
	self:spawnMiniChat()
	learnCommands()

	self.ChatActiveTab = ChatManager.ActiveTab
	self.RequiresChatRefresh = true
	self:updateChatTabs()
	self.ChatHolder:hide(true)
end

---@param event ChatEvent
---@param value any
local function onChatEvent(event, value)
	if (TBHud.ChatHolderItems == nil) then return end

	if (event == "message") then
		if (TBHud.ChatHolder:isDisplayed()) then
			if (value.tab == ChatManager.ActiveTab) then
				TBHud:refreshChat()
			end
		else
			if (value.tab ~= ChatManager.ActiveTab and not value.mentionStart) then
				play_sound(67)
			end
			TBHud.RequiresChatRefresh = true
		end
		if (ChatManager.GetTab(value.tab) ~= nil) then
			TBHud.__waitingWhisper = false
			TBHud:updateChatTabs()
		end
	elseif (event == "removed") then
		TBHud:removeChatMessage(value)
	elseif (event == "cleared") then
		TBHud:clearChatTab(value)
		if (value == TBHud.ChatActiveTab) then
			if (TBHud.ChatHolder:isDisplayed()) then
				TBHud:refreshChat()
			else
				TBHud.RequiresChatRefresh = true
			end
		end
	elseif (event == "tabs") then
		TBHud:updateChatTabs()
	elseif (event == "active") then
		TBHud:onChatTabSwitched()
	end
end

ChatManager.Listen(HOOK_SET, onChatEvent)
add_hook("new_mp_game", HOOK_SET, function()
		disable_menu_keyboard()
		TBHud:toggleChat(false)
	end)
