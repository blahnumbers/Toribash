require("toriui.uielement3d")
require("system.chat_manager")

if (ChatDesktopTabs == nil) then
	---**Desktop chat tabs class**
	---
	---**Version 5.80**
	---* Initial release
	---@class ChatDesktopTabs
	---@field MainElement UIElement?
	---@field BadgesElement UIElement? Separate from the tabs because heads are drawn over them
	---@field TabItems table<integer, ChatDesktopTabItem>
	---@field RequiresHeadsCheck boolean
	ChatDesktopTabs = {
		Globalid = 1020,
		BadgesGlobalid = 1023,
		HookName = "__tbDesktopChatTabs",
		TabSize = 26,
		TabSpacing = 8,
		PosX = 8,
		PosY = 76,
		TabItems = {},
		RequiresHeadsCheck = false,
		ver = 5.80
	}
	ChatDesktopTabs.__index = ChatDesktopTabs
end

---@class ChatDesktopTabItem
---@field button UIElement
---@field badge UIElement
---@field username string
---@field head UIElement3D?
---@field isActive boolean Whether the tab is open or has unread messages

local TAB_FONT = FONTS.LMEDIUM
local NAME_SCALE = 0.62
local NAME_COLOR = { 0.56, 0.09, 0.09, 1 }
local ICON_COLOR = { 0.24, 0.24, 0.24, 1 }

---@param color Color
---@param shade number
---@param alpha number
---@return Color
function ChatDesktopTabs.GetShade(color, shade, alpha)
	return { color[1] * shade, color[2] * shade, color[3] * shade, alpha }
end

---Returns whether we have a custom head texture to show for the player
---@param username string
---@return boolean
function ChatDesktopTabs.HasHead(username)
	local items = PlayerInfo:getItems(username, PLAYERINFO_CSCOPE_TEXTURES)
	return items.textures.head.equipped and Files.Exists("../custom/" .. username .. "/head.tga")
end

---Displays player's head inside of a tab button
---@param tabButton UIElement
---@param username string
---@param isSelected boolean
---@return UIElement3D
function ChatDesktopTabs:spawnHead(tabButton, username, isSelected)
	-- Selected tab has a red outline, otherwise the head should cover the whole button
	local overlap = isSelected and 0 or 2
	local headHolder = tabButton:addChild({
		-- Viewports get rounded to whole pixels, offset makes sure the head stays centered
		pos = { -self.TabSize - overlap + 0.25, -self.TabSize - overlap - 0.5 },
		size = { self.TabSize + overlap * 2 + 0.25, self.TabSize + overlap * 2 + 0.25 }
	})
	local avatar = TBMenu:showPlayerHeadAvatar(headHolder, username)
	avatar.rootHolder:resetRotation()
	avatar.rootHolder:moveTo(0, -0.6, 0)
	for i = 2, #avatar.avatarObjects do
		avatar.avatarObjects[i]:hide(true)
	end
	avatar.avatarObjects[1].bgColor = { 1, 1, 1, 1 }
	return avatar.avatarObjects[1]
end

---Displays tab name and a close button next to the selected tab
---@param tab ChatTab
---@param name string
---@param posX number
---@return number width
function ChatDesktopTabs:spawnTabName(tab, name, posX)
	local nameWidth = get_string_length(name, TAB_FONT) * NAME_SCALE
	local tabName = self.MainElement:addChild({
		pos = { posX + 5, 0 },
		size = { nameWidth + 3, self.TabSize - 3 },
		uiColor = NAME_COLOR
	})
	tabName:addAdaptedText(false, name, nil, nil, TAB_FONT, LEFTMID, NAME_SCALE, NAME_SCALE)

	local closeSize = 15
	local closeButton = self.MainElement:addChild({
		pos = { posX + nameWidth + 10, (self.TabSize - closeSize) / 2 },
		size = { closeSize, closeSize },
		interactive = true,
		bgColor = { 0.6, 0.6, 0.6, 1 },
		hoverColor = { 0.53, 0.53, 0.53, 1 },
		pressedColor = { 0.47, 0.47, 0.47, 1 },
		shapeType = ROUNDED,
		rounded = closeSize / 2
	})
	closeButton:addCustomDisplay(function()
		-- Cross texture is unreadable at this size
		local x, y = closeButton.pos.x + closeSize / 2, closeButton.pos.y + closeSize / 2
		set_color(1, 1, 1, 1)
		draw_line(x - 3.2, y - 3.2, x + 3.2, y + 3.2, 1.7)
		draw_line(x - 3.2, y + 3.2, x + 3.2, y - 3.2, 1.7)
	end)
	closeButton:addMouseUpHandler(function()
		ChatManager.CloseTab(tab.id)
	end)
	return math.ceil(nameWidth + 25)
end

---Displays a tab button
---@param tab ChatTab
---@param posX number
---@return number width
function ChatDesktopTabs:spawnTab(tab, posX)
	local isRoom = tab.id == 0
	local isSelected = tab.id == ChatManager.ActiveTab
	local username = isRoom and "" or tab.isGlobal and tab.name or PlayerInfo.Get(tab.name).username
	local size = self.TabSize

	local tabButton = self.MainElement:addChild({
		pos = { posX, 0 },
		size = { size, size },
		interactive = true,
		bgColor = { 0, 0, 0, 0 },
		hoverColor = { 0, 0, 0, 0 },
		pressedColor = { 0, 0, 0, 0 },
		shapeType = ROUNDED,
		rounded = size / 2
	})
	tabButton:addMouseUpHandler(function()
		ChatManager.SetActiveTab(tab.id)
	end)
	local tabBadge = self.BadgesElement:addChild({
		pos = { posX + size - 11, -size - 5 },
		size = { 16, 16 },
		bgColor = TB_MENU_DEFAULT_YELLOW,
		uiColor = { 0.1, 0.1, 0, 1 },
		shapeType = ROUNDED,
		rounded = 8
	})
	---@type ChatDesktopTabItem
	local tabItem = { button = tabButton, badge = tabBadge, username = username, isActive = isSelected }
	self.TabItems[tab.id] = tabItem

	if (isRoom or tab.isGlobal) then
		-- Chat texture has a wider empty border
		local iconShift = isRoom and 5 or 3
		tabButton:addChild({
			shift = { iconShift, iconShift },
			bgImage = isRoom and TB_MENU_FRIENDS_BUTTON or "../textures/menu/general/buttons/chat.tga",
			imageColor = isSelected and UICOLORWHITE or ChatDesktopTabs.GetShade(ICON_COLOR, 1, 0.7)
		})
	elseif (self.HasHead(username)) then
		if (not isSelected) then
			tabButton:addChild({
				shift = { 1, 1 },
				bgColor = { 0.74, 0.74, 0.74, 1 },
				shapeType = ROUNDED,
				rounded = size / 2 - 1
			})
		end
		tabItem.head = self:spawnHead(tabButton, username, isSelected)
		tabButton:addCustomDisplay(function()
			local isHovered = tabButton.hoverState ~= BTN_NONE
			tabItem.head.bgColor[4] = (tabItem.isActive or isHovered) and 1 or 0.55
		end)
	else
		local tabLetter = tabButton:addChild({
			shift = isSelected and { 2, 2 } or { 0, 0 },
			bgColor = isSelected and TB_MENU_DEFAULT_INACTIVE_COLOR or nil,
			uiColor = ICON_COLOR,
			shapeType = ROUNDED,
			rounded = size / 2
		})
		tabLetter:addAdaptedText(isSelected == false, utf8.upper(utf8.sub(username, 1, 1)), 1, nil, TAB_FONT, CENTERMID, 0.6, 0.6)
	end
	self:refreshTab(tab)

	if (isSelected and not isRoom) then
		return size + self:spawnTabName(tab, username, posX + size)
	end
	local tabPopup = TBMenu:displayPopup(tabButton, isRoom and (tab.name ~= "" and tab.name or "Game") or username, true)
	if (tabPopup ~= nil) then
		tabPopup:moveTo(0, -size - tabPopup.size.h - 5)
	end
	return size
end

---Updates tab colors and its unread messages badge
---@param tab ChatTab
function ChatDesktopTabs:refreshTab(tab)
	local tabItem = self.TabItems[tab.id]
	if (tabItem == nil) then
		return
	end

	local isSelected = tab.id == ChatManager.ActiveTab
	tabItem.isActive = isSelected or tab.unread > 0
	if (tabItem.head == nil or isSelected) then
		local color = isSelected and TB_MENU_DEFAULT_BG_COLOR or TB_MENU_DEFAULT_INACTIVE_COLOR
		tabItem.button.bgColor = ChatDesktopTabs.GetShade(color, 1, tabItem.isActive and 1 or 0.7)
		tabItem.button.hoverColor = ChatDesktopTabs.GetShade(color, tabItem.isActive and 0.85 or 1, 1)
		tabItem.button.pressedColor = ChatDesktopTabs.GetShade(color, tabItem.isActive and 0.72 or 1, 1)
	end

	if (isSelected or tab.unread == 0) then
		tabItem.badge:hide(true)
		return
	end
	local unread = tab.unread > 9 and "9+" or tostring(tab.unread)
	tabItem.badge.size.w = math.max(16, get_string_length(unread, TAB_FONT) * 0.5 + 9)
	tabItem.badge:show(true)
	tabItem.badge:addAdaptedText(false, unread, nil, nil, TAB_FONT, CENTERMID, 0.5, 0.5)
end

---Rebuilds the tabs
function ChatDesktopTabs:reload()
	local oldMain, oldBadges = self.MainElement, self.BadgesElement
	local rect = { pos = { self.PosX, WIN_H - self.PosY }, size = { WIN_W - self.PosX, self.TabSize } }
	self.MainElement = UIElement.new({ globalid = self.Globalid, pos = rect.pos, size = rect.size })
	self.BadgesElement = UIElement.new({ globalid = self.BadgesGlobalid, pos = rect.pos, size = rect.size })
	self.TabItems = {}

	local posX = 0
	for _, tab in ipairs(ChatManager.Tabs) do
		posX = posX + self:spawnTab(tab, posX) + self.TabSpacing
	end
	-- Old elements go last so that textures they share with the new ones don't get reloaded
	if (oldMain ~= nil) then
		oldMain:kill()
		oldBadges:kill()
	end
end

---Checks whether any of the tabs can display player's head now
function ChatDesktopTabs:checkHeads()
	self.RequiresHeadsCheck = false
	for id, tabItem in pairs(self.TabItems) do
		if (tabItem.head == nil and tabItem.username ~= "" and self.HasHead(tabItem.username)) then
			self:reload()
			return
		end
	end
end

---Shows or hides the tabs
---@param state boolean
function ChatDesktopTabs:toggle(state)
	if (self.MainElement == nil) then
		self:reload()
	end
	if (state and self.RequiresHeadsCheck) then
		self:checkHeads()
	end
	if (self.MainElement:isDisplayed() ~= state) then
		if (state) then
			self.MainElement:show()
			self.BadgesElement:show()
		else
			self.MainElement:hide()
			self.BadgesElement:hide()
		end
	end
end

---@param phase integer
function ChatDesktopTabs:draw(phase)
	if (self.MainElement == nil or not self.MainElement:isDisplayed()) then
		return
	end
	if (phase == 0) then
		UIElement.drawVisuals(self.Globalid)
	elseif (phase == 1) then
		UIElement3D.drawViewport(self.Globalid)
	else
		UIElement.drawVisuals(self.BadgesGlobalid)
	end
end

ChatManager.Listen(ChatDesktopTabs.HookName, function(event, value)
	if (event == "tabs" or event == "active") then
		ChatDesktopTabs:reload()
	elseif (event == "message" and value.tab ~= ChatManager.ActiveTab) then
		local tab = ChatManager.GetTab(value.tab)
		if (tab ~= nil) then
			ChatDesktopTabs:refreshTab(tab)
		end
	end
end)
add_hook("resolution_changed", ChatDesktopTabs.HookName, function() ChatDesktopTabs:reload() end)
add_hook("downloader_complete", ChatDesktopTabs.HookName, function() ChatDesktopTabs.RequiresHeadsCheck = true end)
