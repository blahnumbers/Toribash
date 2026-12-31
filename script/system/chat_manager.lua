require("system.ignore_manager")
require("system.playerinfo_manager")

---@class ChatLine
---@field text string As shown: the player's name without its brackets, the censor applied
---@field nameEnd integer Bytes of `text` that belong to the player's name, 0 when nobody said it
---@field type ChatMessageType
---@field tab integer
---@field clock number When it arrived
---@field isOwn boolean Whether it was sent by the local player
---@field mentionStart integer? Where the local player's name is in `text`, when somebody else said it
---@field mentionEnd integer?
---@field hasLink boolean? Set once it's laid out

---@class ChatTab
---@field id integer 0 is the room's own tab
---@field name string
---@field unread integer Global chat only counts messages with the player's name
---@field isGlobal boolean Whether it's the chat with players of all rooms

---@alias ChatEvent
---| "message" A message arrived, passed as the second argument
---| "removed" The oldest message was dropped to make room, passed as the second argument
---| "cleared" A tab lost all its messages, its id is the second argument
---| "tabs" Tabs were opened, closed or renamed
---| "active" Another tab was opened

if (ChatManager == nil) then
	---**Chat manager class**
	---
	---Messages, tabs and sending for both desktop and mobile chat
	---
	---**Version 5.80**
	---* Initial release
	---@class ChatManager
	---@field Lines table<integer, ChatLine[]> Messages of each tab, oldest first
	---@field Tabs ChatTab[]
	---@field ActiveTab integer
	---@field History string[] Previously sent messages, oldest first
	---@field MaxLines integer Max number of messages per tab
	---@field MaxLength integer Max size of a command in bytes
	ChatManager = {
		Lines = { [0] = {} },
		Tabs = { { id = 0, name = "", unread = 0, isGlobal = false } },
		ActiveTab = 0,
		History = {},
		MaxLines = 1024,
		MaxLength = 255,
		HookName = "__tbChatManager",
		ver = 5.80
	}
	ChatManager.__index = ChatManager
end

---Helper functions for **ChatManager** class
local ChatManagerInternal = {}

local MAX_TABS = 8
---How the client calls the tab of global chat
local GLOBAL_TAB = "Global chat"
---Seconds between checks for tabs the client closed by itself, when leaving a room
local TABS_REFRESH = 0.5
---Min seconds between two mention sounds
local MENTION_SOUND_DELAY = 3
local MENTION_SOUND = 67

---@type table<string, fun(event: ChatEvent, value: any)>
local listeners = {}
local tabsStale = true
local tabsCheckedAt = -math.huge
local mentionSoundAt = -math.huge
---How far back in what was typed before the input is, 0 for not at all
local historyStep = 0

---@param event ChatEvent
---@param value any
function ChatManagerInternal.Notify(event, value)
	for _, listener in pairs(listeners) do
		listener(event, value)
	end
end

---Calls back on every change, under a name so a view that's loaded again replaces itself
---@param name string
---@param callback fun(event: ChatEvent, value: any)
function ChatManager.Listen(name, callback)
	listeners[name] = callback
end

---Splits the color and font codes off the front of a text
---@param text string
---@return string codes
---@return string rest
function ChatManagerInternal.SplitCodes(text)
	local codes = ""
	while (true) do
		local code = text:match("^[%^~]%d%d") or text:match("^%%%d%d%d")
		if (not code) then
			return codes, text
		end
		codes, text = codes .. code, text:sub(#code + 1)
	end
end

---"<name> message" is shown as "name: message", and the "* " in front of the game's own messages is left out
---@param text string
---@param isPlayer boolean
---@return string
---@return integer nameEnd
function ChatManagerInternal.FormatMessage(text, isPlayer)
	local codes, rest = ChatManagerInternal.SplitCodes(text)
	if (isPlayer) then
		local name, body = rest:match("^<([^>]+)>(.*)$")
		if (name) then
			local head = codes .. name .. ":"
			local _, said = ChatManagerInternal.SplitCodes(body)
			return head .. (said:sub(1, 1) == " " and "" or " ") .. body, #head
		end
	elseif (rest:sub(1, 1) == "*") then
		return codes .. rest:sub(2):gsub("^ ", ""), 0
	end
	return text, 0
end

---@param name string May include color codes and a clan tag
---@return boolean
function ChatManagerInternal.IsOwnName(name)
	return PlayerInfo.Get(name).username:lower() == PlayerInfo.Get().username:lower()
end

---Finds local player's name in the text as a whole word
---@param text string
---@param position integer Where to start looking
---@return integer? first
---@return integer? last
function ChatManagerInternal.FindOwnName(text, position)
	local name = PlayerInfo.Get().username:lower()
	if (name == "") then
		return nil
	end
	-- Codes are blanked and not removed so that positions stay the same
	text = text:gsub("[%^~]%d%d", "   "):gsub("%%%d%d%d", "    "):lower()
	local first = (" " .. text .. " "):find("[^%w_]" .. name:gsub("%p", "%%%0") .. "[^%w_]", position)
	return first, first and first + #name - 1
end

---@param id integer
---@return ChatTab?
function ChatManager.GetTab(id)
	for _, tab in ipairs(ChatManager.Tabs) do
		if (tab.id == id) then
			return tab
		end
	end
	return nil
end

---@param tab ChatTab
---@param line ChatLine
function ChatManagerInternal.CountUnread(tab, line)
	if (not line.isOwn and (not tab.isGlobal or line.mentionStart)) then
		tab.unread = tab.unread + 1
	end
end

---Updates the list of open tabs. Client clears the name of a tab when it's closed.
function ChatManagerInternal.RefreshTabs()
	tabsStale, tabsCheckedAt = false, os.clock_real()
	local room = get_room_info()
	local open, changed = {}, false
	for id = 0, MAX_TABS - 1 do
		local name = id == 0 and (room and room.name or "") or get_chat_tab_name(id)
		if (id == 0 or name ~= "") then
			local tab = ChatManager.GetTab(id)
			if (tab and id > 0 and tab.name ~= name and tab.name ~= "") then
				-- It was closed and its place was used for another one
				tab, ChatManager.Lines[id] = nil, nil
			end
			if (not tab) then
				tab, changed = { id = id, name = name, unread = 0, isGlobal = name == GLOBAL_TAB }, true
				for _, line in ipairs(id ~= ChatManager.ActiveTab and ChatManager.Lines[id] or {}) do
					ChatManagerInternal.CountUnread(tab, line)
				end
			end
			changed = changed or tab.name ~= name
			tab.name = name
			table.insert(open, tab.isGlobal and 2 or #open + 1, tab)
		end
	end
	changed = changed or #open ~= #ChatManager.Tabs
	ChatManager.Tabs = open
	if (not changed) then
		return
	end
	for id in pairs(ChatManager.Lines) do
		if (not ChatManager.GetTab(id)) then
			ChatManager.Lines[id] = nil
		end
	end
	if (not ChatManager.GetTab(ChatManager.ActiveTab)) then
		ChatManager.SetActiveTab(0)
	end
	ChatManagerInternal.Notify("tabs")
end

---@param id integer
function ChatManager.SetActiveTab(id)
	local tab = ChatManager.GetTab(id)
	if (not tab and id ~= 0) then
		return
	end
	if (tab) then
		tab.unread = 0
	end
	if (ChatManager.ActiveTab ~= id) then
		ChatManager.ActiveTab = id
		ChatManagerInternal.Notify("active")
	end
end

---@param id integer
function ChatManager.CloseTab(id)
	if (id < 1 or not ChatManager.GetTab(id)) then
		return
	end
	close_chat_tab(id)
	ChatManagerInternal.RefreshTabs()
end

---@param id integer
function ChatManager.Clear(id)
	ChatManager.Lines[id] = {}
	ChatManagerInternal.Notify("cleared", id)
end

---Messages of the open tab
---@return ChatLine[]
function ChatManager.GetActiveLines()
	local lines = ChatManager.Lines[ChatManager.ActiveTab]
	if (not lines) then
		lines = {}
		ChatManager.Lines[ChatManager.ActiveTab] = lines
	end
	return lines
end

---@param text string
---@param type ChatMessageType
---@param tab integer
function ChatManagerInternal.OnMessage(text, type, tab)
	if (tab < 0 or tab >= MAX_TABS) then
		return
	end
	-- What run_cmd("clear") leaves behind: the client only cleared its own copy
	if (text:match("^clear%s*$") and type == MSGTYPE.INGAME) then
		ChatManager.Clear(ChatManager.ActiveTab)
		return
	end
	if (get_option("chatcensor") % 2 == 1) then
		text = ChatIgnore.FilterInput(text)
	end
	local isPlayer = type == MSGTYPE.USER or type == MSGTYPE.PLAYER or type == MSGTYPE.WHISPER
	for part in (text .. "\n"):gmatch("(.-)\r?\n") do
		if (part ~= "") then
			local shown, nameEnd = ChatManagerInternal.FormatMessage(part, isPlayer)
			---@type ChatLine
			local line = { text = shown, nameEnd = nameEnd, type = type, tab = tab, clock = os.clock_real(),
				isOwn = nameEnd > 0 and ChatManagerInternal.IsOwnName(shown:sub(1, nameEnd - 1)) }
			-- Everything in a whisper is meant for the player already
			if ((tab == 0 or get_chat_tab_name(tab) == GLOBAL_TAB) and nameEnd > 0 and not line.isOwn and get_option("chatmentions") ~= 0) then
				line.mentionStart, line.mentionEnd = ChatManagerInternal.FindOwnName(shown, nameEnd + 1)
			end
			local lines = ChatManager.Lines[tab]
			if (not lines) then
				-- The client opens a whisper's tab just before its first message
				lines, tabsStale = {}, true
				ChatManager.Lines[tab] = lines
			end
			if (#lines >= ChatManager.MaxLines) then
				ChatManagerInternal.Notify("removed", table.remove(lines, 1))
			end
			lines[#lines + 1] = line
			local openTab = ChatManager.GetTab(tab)
			if (openTab and tab ~= ChatManager.ActiveTab) then
				ChatManagerInternal.CountUnread(openTab, line)
			end
			if (line.mentionStart and line.clock - mentionSoundAt > MENTION_SOUND_DELAY) then
				mentionSoundAt = line.clock
				play_sound(MENTION_SOUND)
			end
			ChatManagerInternal.Notify("message", line)
		end
	end
end

---Returns max length of the message in bytes. \
---Server ignores longer room and global messages and cuts longer whispers.
---@param text string
---@return integer
function ChatManager.GetMaxLength(text)
	if (text:sub(1, 1) == "/") then
		return ChatManager.MaxLength
	end
	local tab = ChatManager.GetTab(ChatManager.ActiveTab)
	return (ChatManager.ActiveTab == 0 or tab and tab.isGlobal) and 123 or 200
end

---Cuts text to the length that can be sent
---@param text string
---@return string
function ChatManager.TrimText(text)
	while (#text > ChatManager.GetMaxLength(text)) do
		text = utf8.safe_sub(text, 1, utf8.safe_len(text) - 1)
	end
	return text
end

---Sends a message to the open tab, or runs a command
---@param text string
function ChatManager.Send(text)
	text = text:gsub("[\r\n]", "")
	text = ChatManager.TrimText(text)
	if (text == "") then
		return
	end
	add_chat_history(text)
	if (ChatManager.History[#ChatManager.History] ~= text) then
		table.insert(ChatManager.History, text)
	end
	historyStep = 0

	local command = text:lower():match("^/(%S+)%s*$")
	send_chat_message(text, ChatManager.ActiveTab)
	if (command == "clear" or command == "cl") then
		ChatManager.Clear(ChatManager.ActiveTab)
	end
	-- /addtab, /closetab
	ChatManagerInternal.RefreshTabs()
end

---What was typed before or after what the input shows now, "" past the newest
---@param back boolean
---@return string
function ChatManager.StepHistory(back)
	historyStep = math.max(0, math.min(#ChatManager.History, historyStep + (back and 1 or -1)))
	return historyStep == 0 and "" or ChatManager.History[#ChatManager.History - historyStep + 1]
end

if (#ChatManager.History == 0) then
	for _, text in ipairs(get_chat_history()) do
		if (text ~= "") then
			table.insert(ChatManager.History, text)
		end
	end
end

add_hook("console_post", ChatManager.HookName, ChatManagerInternal.OnMessage)
add_hook("pre_draw", ChatManager.HookName, function()
	if (tabsStale or os.clock_real() - tabsCheckedAt > TABS_REFRESH) then
		ChatManagerInternal.RefreshTabs()
	end
end)

return ChatManager
