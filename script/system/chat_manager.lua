---Chat manager
---Everything about the chat that doesn't depend on how it looks: messages, tabs, unread counts, what was typed before
---and sending. The desktop chat (chat_desktop.lua) and the touch chat (chat_touch.lua) are two views of it (as of 5.80)

require("system.ignore_manager")

---@class ChatLine
---@field text string As shown: the player's name without its brackets, the censor applied
---@field name_end integer Bytes of `text` that belong to the player's name, 0 when nobody said it
---@field type ChatMessageType
---@field tab integer
---@field clock number When it arrived
---@field has_link boolean? Set once it's laid out

---@class ChatTab
---@field id integer 0 is the room's own tab
---@field name string
---@field whisper boolean
---@field unread integer

---@alias ChatEvent
---| "message" A message arrived, passed as the second argument
---| "removed" The oldest message was dropped to make room, passed as the second argument
---| "cleared" A tab lost all its messages, its id is the second argument
---| "tabs" Tabs were opened, closed or renamed
---| "active" Another tab was opened

---@class ChatManager
---@field Lines table<integer, ChatLine[]> Messages of each tab, oldest first
---@field Tabs ChatTab[]
---@field ActiveTab integer
---@field History string[] What was typed before, oldest first
---@field MaxLines integer How many messages each tab keeps
ChatManager = ChatManager or {
	Lines = { [0] = {} },
	Tabs = { { id = 0, name = "", whisper = false, unread = 0 } },
	ActiveTab = 0,
	History = {},
	MaxLines = 1024,
	HookName = "__tbChatManager",
}

local MAX_TABS = 8
---The most bytes the client takes in one message or command
local MAX_INPUT = 255
---Seconds between checks for tabs the client closed by itself, when leaving a room
local TABS_REFRESH = 0.5

---@type table<string, fun(event: ChatEvent, value: any)>
local listeners = {}
local tabs_stale = true
local tabs_checked_at = -math.huge
---How far back in what was typed before the input is, 0 for not at all
local history_step = 0

---@param event ChatEvent
---@param value any
local function notify(event, value)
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

---@param name string
function ChatManager.StopListening(name)
	listeners[name] = nil
end

---Splits the colour and font codes off the front of a text
---@param text string
---@return string codes
---@return string rest
local function split_codes(text)
	local codes = ""
	while true do
		local code = text:match("^[%^~]%d%d") or text:match("^%%%d%d%d")
		if not code then
			return codes, text
		end
		codes, text = codes .. code, text:sub(#code + 1)
	end
end

---"<name> message" is shown as "name: message", and the "* " in front of the game's own messages is left out
---@param text string
---@param is_player boolean
---@return string
---@return integer name_end
local function format_message(text, is_player)
	local codes, rest = split_codes(text)
	if is_player then
		local name, body = rest:match("^<([^>]+)>(.*)$")
		if name then
			local head = codes .. name .. ":"
			local _, said = split_codes(body)
			return head .. (said:sub(1, 1) == " " and "" or " ") .. body, #head
		end
	elseif rest:sub(1, 1) == "*" then
		return codes .. rest:sub(2):gsub("^ ", ""), 0
	end
	return text, 0
end

---@param id integer
---@return ChatTab?
function ChatManager.GetTab(id)
	for _, tab in ipairs(ChatManager.Tabs) do
		if tab.id == id then
			return tab
		end
	end
	return nil
end

---Asks the client which tabs are open
local function refresh_tabs()
	tabs_stale, tabs_checked_at = false, os.clock_real()
	local open, changed = {}, false
	for i, found in ipairs(get_chat_tabs()) do
		if found.id == 0 then
			local room = get_room_info()
			found.name = room and room.name or ""
		end
		local known = ChatManager.GetTab(found.id)
		if known and (found.id == 0 or known.name == "" or known.name == found.name) then
			changed = changed or known.name ~= found.name or known.whisper ~= found.whisper
			known.name, known.whisper = found.name, found.whisper
			open[i] = known
		else
			-- A closed tab's place is used again for the next one
			if known then
				ChatManager.Lines[found.id] = nil
			end
			open[i], changed = { id = found.id, name = found.name, whisper = found.whisper, unread = 0 }, true
			local lines = ChatManager.Lines[found.id]
			if lines and found.id ~= ChatManager.ActiveTab then
				open[i].unread = #lines
			end
		end
	end
	changed = changed or #open ~= #ChatManager.Tabs
	ChatManager.Tabs = open
	if not changed then
		return
	end
	for id in pairs(ChatManager.Lines) do
		if not ChatManager.GetTab(id) then
			ChatManager.Lines[id] = nil
		end
	end
	if not ChatManager.GetTab(ChatManager.ActiveTab) then
		ChatManager.SetActiveTab(0)
	end
	notify("tabs")
end

---@param id integer
function ChatManager.SetActiveTab(id)
	local tab = ChatManager.GetTab(id)
	if not tab and id ~= 0 then
		return
	end
	if tab then
		tab.unread = 0
	end
	if ChatManager.ActiveTab ~= id then
		ChatManager.ActiveTab = id
		notify("active")
	end
end

---@param id integer
function ChatManager.CloseTab(id)
	if id < 1 or not ChatManager.GetTab(id) then
		return
	end
	close_chat_tab(id)
	refresh_tabs()
end

---@param id integer
function ChatManager.Clear(id)
	ChatManager.Lines[id] = {}
	notify("cleared", id)
end

---Messages of the open tab
---@return ChatLine[]
function ChatManager.GetActiveLines()
	local lines = ChatManager.Lines[ChatManager.ActiveTab]
	if not lines then
		lines = {}
		ChatManager.Lines[ChatManager.ActiveTab] = lines
	end
	return lines
end

---@param text string
---@param type ChatMessageType
---@param tab integer
local function on_message(text, type, tab)
	if tab < 0 or tab >= MAX_TABS then
		return
	end
	-- What run_cmd("clear") leaves behind: the client only cleared its own copy
	if text:match("^clear%s*$") and type == MSGTYPE.INGAME then
		ChatManager.Clear(ChatManager.ActiveTab)
		return
	end
	if get_option("chatcensor") % 2 == 1 then
		text = ChatIgnore.FilterInput(text)
	end
	local is_player = type == MSGTYPE.USER or type == MSGTYPE.PLAYER or type == MSGTYPE.WHISPER
	for part in (text .. "\n"):gmatch("(.-)\r?\n") do
		if part ~= "" then
			local shown, name_end = format_message(part, is_player)
			---@type ChatLine
			local line = { text = shown, name_end = name_end, type = type, tab = tab, clock = os.clock_real() }
			local lines = ChatManager.Lines[tab]
			if not lines then
				-- The client opens a whisper's tab just before its first message
				lines, tabs_stale = {}, true
				ChatManager.Lines[tab] = lines
			end
			if #lines >= ChatManager.MaxLines then
				notify("removed", table.remove(lines, 1))
			end
			lines[#lines + 1] = line
			local open_tab = ChatManager.GetTab(tab)
			if open_tab and tab ~= ChatManager.ActiveTab then
				open_tab.unread = open_tab.unread + 1
			end
			notify("message", line)
		end
	end
end

---Sends a message to the open tab, or runs a command
---@param text string
function ChatManager.Send(text)
	text = text:gsub("[\r\n]", "")
	while #text > MAX_INPUT do
		text = utf8.safe_sub(text, 1, utf8.safe_len(text) - 1)
	end
	if text == "" then
		return
	end
	add_chat_history(text)
	if ChatManager.History[#ChatManager.History] ~= text then
		table.insert(ChatManager.History, text)
	end
	history_step = 0

	local command = text:lower():match("^/(%S+)%s*$")
	send_chat_message(text, ChatManager.ActiveTab)
	if command == "clear" or command == "cl" then
		ChatManager.Clear(ChatManager.ActiveTab)
	end
	-- /addtab, /closetab
	refresh_tabs()
end

---What was typed before or after what the input shows now, "" past the newest
---@param back boolean
---@return string
function ChatManager.StepHistory(back)
	history_step = math.max(0, math.min(#ChatManager.History, history_step + (back and 1 or -1)))
	return history_step == 0 and "" or ChatManager.History[#ChatManager.History - history_step + 1]
end

if #ChatManager.History == 0 then
	for _, text in ipairs(get_chat_history()) do
		if text ~= "" then
			table.insert(ChatManager.History, text)
		end
	end
end

add_hook("console_post", ChatManager.HookName, on_message)
add_hook("pre_draw", ChatManager.HookName, function()
	if tabs_stale or os.clock_real() - tabs_checked_at > TABS_REFRESH then
		refresh_tabs()
	end
end)

return ChatManager
