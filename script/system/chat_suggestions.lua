---What the chat suggests while you type: commands with their usage, game rules, options, mods and player names.
---Works out the suggestions only, showing them is up to the desktop and the touch chat (as of 5.80)

---@class ChatSuggestion
---@field text string As shown, with colours
---@field fill string What the input holds once it's picked
---@field exact boolean Whether it's exactly what was typed
---@field submit boolean? Complete as it is and safe to send straight away
---@field word string? What Tab completes to, without what's in front of it

---@class ChatSuggestionEntry : ChatCommand
---@field first string First word of the name
---@field full string The client's name for it when `first` is its short one, such as download for dl
---@field level integer
---@field online boolean?
---@field offline boolean?

---What the local player may use
---@class ChatPermissions
---@field online boolean
---@field level integer 0 for everyone, then `AUTH_LEVELS`
---@field fighter boolean

ChatSuggestions = ChatSuggestions or {}

local AUTH_LEVELS = { halfop = 1, op = 2, admin = 3 }
---Seconds the player's permissions and the list of mods are reused for
local PERMISSION_REFRESH = 1
local MODS_REFRESH = 10
local MAX_SUGGESTIONS = 100
---Commands the client has that nobody should be offered
local HIDDEN = { invokecrash = true, unpause = true, giftnudge = true }

---@type ChatCommandList
local described = require("system.chat_commands")
local client = get_chat_commands()

---@type ChatSuggestionEntry[]
local entries = {}
---@type table<string, string>
local names_by_alias = {}

local function load_entries()
	local by_name, listed = {}, {}
	for _, command in ipairs(client.commands) do
		by_name[command.name:lower()] = command
		if command.alias ~= "" then
			names_by_alias[command.alias:lower()] = command.name:lower()
		end
	end
	for _, command in ipairs(described.commands) do
		local first = command.name:match("^%S+")
		local full = by_name[first:lower()] and first:lower() or names_by_alias[first:lower()] or first:lower()
		local known = by_name[full]
		listed[full] = true
		if known or command.room then
			-- Who may use it says when it works better than the client does
			local has_rule = command.room or command.auth
			entries[#entries + 1] = {
				name = command.name, first = first, full = full, args = command.args, info = command.info,
				room = command.room, fighter = command.fighter, submit = command.submit, ending = command.ending,
				level = AUTH_LEVELS[command.auth] or 0,
				online = has_rule and true or known.online, offline = has_rule and true or known.offline,
			}
		end
	end
	for _, command in ipairs(client.commands) do
		if not listed[command.name:lower()] and not HIDDEN[command.name] then
			local usage = command.usage:gsub("[<>]", "")
			entries[#entries + 1] = {
				name = command.name, first = command.name, full = command.name:lower(), args = usage ~= "" and usage or nil,
				level = 0, online = command.online, offline = command.offline,
			}
		end
	end
	for i = #entries, 1, -1 do
		if HIDDEN[entries[i].name] then
			table.remove(entries, i)
		end
	end
end
load_entries()

---@type ChatPermissions?
local permissions
local permissions_read_at = -math.huge

---The server's view of the local player: admins (staff, event and help squad), room operators, half-operators.
---Offline everything is allowed. Online and not found in the room yet, only commands for everyone show
---@return ChatPermissions
function ChatSuggestions.GetPermissions()
	if permissions and UIElement.clock - permissions_read_at < PERMISSION_REFRESH then
		return permissions
	end
	local world = get_world_state()
	---@type ChatPermissions
	local result = { online = false, level = AUTH_LEVELS.admin, fighter = true }
	if world.game_type == 1 then
		result = { online = true, level = 0, fighter = false }
		local netid = get_current_netid()
		---@param info QueuePlayerInfo?
		---@param is_fighter boolean
		local function check(info, is_fighter)
			if not info or info.netid ~= netid then
				return false
			end
			if info.admin or info.eventsquad or info.helpsquad then
				result.level = AUTH_LEVELS.admin
			elseif info.op then
				result.level = AUTH_LEVELS.op
			elseif info.halfop then
				result.level = AUTH_LEVELS.halfop
			end
			result.fighter = is_fighter
			return true
		end
		local found = false
		for i in pairs(get_bouts() or {}) do
			found = found or check(get_bout_info(i - 1), i <= (world.num_players or 2))
		end
		if not found then
			for i in pairs(get_spectators() or {}) do
				found = found or check(get_spectator_info(i - 1), false)
			end
		end
	end
	permissions, permissions_read_at = result, UIElement.clock
	return result
end

---@param entry ChatSuggestionEntry
---@param access ChatPermissions
---@return boolean
local function is_allowed(entry, access)
	if access.online then
		if not entry.online then
			return false
		end
	elseif entry.room or not entry.offline then
		return false
	end
	return access.level >= entry.level and (not entry.fighter or access.fighter)
end

---@param entry ChatSuggestionEntry
---@param name string? Shown for the name when it isn't the entry's own
---@return string
local function get_usage(entry, name)
	local text = "/" .. (name or entry.name)
	if entry.args then
		local first, last = entry.args:match("^(.-)(%S+)$")
		text = text .. " " .. (first and first ~= "" and "^38" .. first or "") .. "^47" .. (last or entry.args)
	end
	if entry.info then
		text = text .. " %125- " .. entry.info
	end
	return text
end

---@type string[]
local mods = {}
local mods_read_at = -math.huge

---@return string[]
local function get_mods()
	if UIElement.clock - mods_read_at > MODS_REFRESH then
		mods, mods_read_at = {}, UIElement.clock
		for _, file in pairs(get_files("data/mod", "tbm") or {}) do
			mods[#mods + 1] = file
		end
		table.sort(mods, function(a, b)
			return a:lower() < b:lower()
		end)
	end
	return mods
end

---Names of everyone in the room, without clan tags
---@return string[]
local function get_player_names()
	local names, seen = {}, {}
	for _, list in ipairs({ get_bouts() or {}, get_spectators() or {} }) do
		for _, player in ipairs(list) do
			local name = player:gsub("%^%d%d", ""):gsub("%%%d%d%d", "")
			local bare = name:gsub("^.*[%]%)}]", "")
			name = bare ~= "" and bare or name
			if not seen[name] then
				seen[name] = true
				names[#names + 1] = name
			end
		end
	end
	return names
end

---@param text string
---@param start string
---@return boolean
local function starts_with(text, start)
	return text:sub(1, #start):lower() == start:lower()
end

---The words an argument can be, for the commands where that's known
---@param command string
---@param before string Everything between the command and the caret
---@param access ChatPermissions
---@return { word: string, info: string? }[]?
---@return string? typed The part of the argument that's there already
local function get_argument_words(command, before, access)
	local words = {}
	local mod = command == "loadmod" and before or command == "set" and before:lower():match("^mod%s+()")
	if type(mod) == "number" then
		mod = before:sub(mod)
	end
	if mod then
		for _, name in ipairs(get_mods()) do
			words[#words + 1] = { word = name }
		end
		return words, mod
	elseif before:find("%s") then
		return nil
	elseif command == "set" then
		for _, rule in ipairs(client.rules) do
			words[#words + 1] = { word = rule.name, info = described.rules[rule.name] or rule.description }
		end
		if access.online then
			words[#words + 1] = { word = "players", info = described.rules.players }
		end
		return words, before
	elseif command == "option" then
		for _, name in ipairs(client.options) do
			words[#words + 1] = { word = name, info = described.options[name] }
		end
		return words, before
	end
	return nil
end

---@param text string What's in the input
---@param caret integer How many bytes of it are before the caret
---@param is_forced boolean? Asked for with Tab: also when nothing was typed yet, and players' names anywhere
---@return ChatSuggestion[]
function ChatSuggestions.Get(text, caret, is_forced)
	---@type ChatSuggestion[]
	local exact, rows = {}, {}
	---@param row ChatSuggestion
	local function add(row)
		if #exact + #rows < MAX_SUGGESTIONS then
			local list = row.exact and exact or rows
			list[#list + 1] = row
		end
	end
	local before, after = text:sub(1, caret), text:sub(caret + 1)
	local command = before:match("^/(%S*)")
	local access = ChatSuggestions.GetPermissions()

	if command and before == "/" .. command then
		if command == "" and not is_forced then
			return {}
		end
		local typed = command:lower()
		local args = after:match("^%S*%s+(.+)$")
		for _, entry in ipairs(entries) do
			local first = entry.first:lower()
			local is_first = starts_with(first, typed)
			local by_name = is_first or starts_with(entry.full, typed)
			if (by_name or names_by_alias[typed] == entry.full) and is_allowed(entry, access) then
				local name = by_name and not is_first and entry.full .. entry.name:sub(#first + 1) or entry.name
				local fill = "/" .. name
				if args then
					fill = fill .. " " .. args
				elseif entry.args then
					fill = fill .. " "
				end
				add({
					text = get_usage(entry, name), fill = fill,
					exact = first == typed or entry.full == typed or names_by_alias[typed] == entry.full,
					submit = entry.submit and not args, word = by_name and name or nil,
				})
			end
		end
	else
		local typed_args
		if command then
			typed_args = before:match("^/%S+%s+(.*)$")
			local typed = before:lower():gsub("%s+", " ")
			local first = names_by_alias[command:lower()] or command:lower()
			local words, partial = get_argument_words(first, typed_args, access)
			for _, entry in ipairs(entries) do
				if entry.full == first and is_allowed(entry, access) then
					local path = "/" .. command:lower() .. entry.name:lower():sub(#entry.first + 1)
					if entry.name ~= entry.first and path:sub(1, #typed) == typed then
						-- /vip add shows while what's typed leads up to it
						local fill = "/" .. command .. entry.name:sub(#entry.first + 1)
						add({
							text = get_usage(entry), fill = fill .. (entry.args and " " or ""),
							exact = path == typed, submit = entry.submit, word = entry.name:match("%S+$"),
						})
					elseif entry.args and typed:sub(1, #path + 1) == path .. " " then
						local has_args = #typed > #path + 1
						local fill = text
						if entry.ending and has_args and text:sub(-#entry.ending):lower() ~= entry.ending then
							fill = text .. entry.ending
						end
						if not has_args or is_forced and not words or fill ~= text then
							add({ text = get_usage(entry), fill = fill, exact = false })
						end
					end
				end
			end
			if words then
				local head = before:sub(1, #before - #partial)
				local rest = after:gsub("^%S*", "")
				for _, word in ipairs(words) do
					if starts_with(word.word, partial) then
						add({
							text = word.word .. (word.info and word.info ~= "" and " %125- " .. word.info or ""),
							fill = head .. word.word .. (rest == "" and " " or rest),
							exact = word.word:lower() == partial:lower(), word = word.word,
						})
					end
				end
			end
		end
		local partial = before:match("%S*$")
		if is_forced and partial ~= "" and #exact + #rows == 0 or is_forced and command and typed_args ~= "" and #exact == 0 then
			local head = before:sub(1, #before - #partial)
			local rest = after:gsub("^%S*", "")
			for _, name in ipairs(get_player_names()) do
				if partial ~= "" and starts_with(name, partial) then
					add({
						text = name, fill = head .. name .. (rest == "" and " " or rest),
						exact = name:lower() == partial:lower(), word = name,
					})
				end
			end
		end
	end

	for _, row in ipairs(rows) do
		exact[#exact + 1] = row
	end
	return exact
end

---What Tab makes of the text: the only suggestion, or as much as all of them have in common
---@param rows ChatSuggestion[]
---@param text string
---@param caret integer
---@return string? text Nil when there's nothing to add
---@return integer? caret
function ChatSuggestions.Complete(rows, text, caret)
	local common, row
	for _, candidate in ipairs(rows) do
		if candidate.word then
			if not common then
				common, row = candidate.word, candidate
			else
				local length = 0
				while length < #common and common:sub(length + 1, length + 1):lower() == candidate.word:sub(length + 1, length + 1):lower() do
					length = length + 1
				end
				if length < #common or #candidate.word > #common then
					row = nil
				end
				common = common:sub(1, length)
				-- /set has two rows, the one that takes something more goes first
				if row and #candidate.fill > #row.fill then
					row = candidate
				end
			end
		end
	end
	if not common then
		return nil
	end
	local before, after = text:sub(1, caret), text:sub(caret + 1)
	if row then
		local rest = after:gsub("^%S*", "")
		if row.fill == text then
			return nil
		end
		return row.fill, #row.fill - #rest
	end
	-- Mods can have spaces in their names, so what's typed isn't always one word
	local typed = 0
	for length = math.min(#before, #common), 1, -1 do
		if before:sub(-length):lower() == common:sub(1, length):lower() then
			typed = length
			break
		end
	end
	-- Never into the middle of a character
	while #common > typed and common:byte(#common) >= 128 do
		common = common:sub(1, -2)
	end
	if #common <= typed then
		return nil
	end
	before = before:sub(1, #before - typed) .. common
	return before .. after, #before
end

return ChatSuggestions
