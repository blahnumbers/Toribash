---Turns chat messages into rows that fit a width and draws them, with emoji and links. Used by the desktop and the
---touch chat, each with its own font, size and colours (as of 5.80)

require("system.chat_emoji")

---How a chat view wants its text
---@class ChatTextStyle
---@field font FontId
---@field scale number
---@field width number Rows are wrapped at this
---@field emoji number Emoji are drawn this tall and wide
---@field emoji_y number How far below the top of the row they start

---One stretch of a row that looks the same
---@class ChatTextRun
---@field x number From the start of the row
---@field w number
---@field text string? With the colour that was set before it
---@field plain string? Without any colours
---@field emoji ChatEmoji?
---@field is_name boolean? Part of the name of whoever said it
---@field link string? Where it leads

---@class ChatTextRow
---@field runs ChatTextRun[]
---@field width number
---@field line ChatLine

ChatText = ChatText or {}

---Space after an emoji
local EMOJI_GAP = 2
---Seconds the colours read from the client are used for
local COLOUR_REFRESH = 1

---The client's colour for each type of message, a shader option; those with a link have their own
local TYPE_COLOURS = {
	[MSGTYPE.NONE] = { 24, 24 },
	[MSGTYPE.WHISPER] = { 25, 25 },
	[MSGTYPE.SERVER] = { 26, 27 },
	[MSGTYPE.INGAME] = { 28, 29 },
	[MSGTYPE.ECHO] = { 28, 29 },
	[MSGTYPE.USER] = { 30, 32 },
	[MSGTYPE.PLAYER] = { 31, 32 },
}
local LINK_HOVER_COLOUR = 33

---@type table<integer, Color>
local colours = {}
local colours_read_at = -math.huge

---Where a word that's a link leads, nil if it isn't one
---@param word string
---@return string?
local function get_link(word)
	word = word:gsub("%^%d%d", ""):gsub("%%%d%d%d", "")
	if word:find("^https?://%w[^%s]*%.[^%s]") then
		return word
	elseif word:find("^www%.%w[^%s]*%.[^%s]") then
		return "http://" .. word
	end
	return nil
end

---Splits a text into the smallest parts a row can be broken between
---@param line ChatLine
---@return table[]
local function split_words(line)
	local text, words = line.text, {}
	local position, word_start = 1, nil
	local function end_word()
		if word_start then
			local word = text:sub(word_start, position - 1)
			words[#words + 1] = { text = word, link = get_link(word) }
			word_start = nil
		end
	end
	while position <= #text do
		local character = text:sub(position, position)
		if position == line.name_end + 1 then
			end_word()
		end
		if character == " " then
			end_word()
			words[#words + 1] = { text = " ", space = true, is_name = position <= line.name_end or nil }
			position = position + 1
		else
			local code = character == ":" and position > line.name_end and text:match("^:%w+:", position)
			local emoji = code and ChatEmoji.Get(code)
			-- Not inside a link, where the colons belong to the address
			if emoji and not (word_start and get_link(text:sub(word_start, position - 1))) then
				end_word()
				words[#words + 1] = { emoji = emoji }
				position = position + #code
			else
				word_start = word_start or position
				position = position + 1
				if position == line.name_end + 1 then
					end_word()
					words[#words].is_name = true
				elseif position <= line.name_end and text:sub(position, position) == " " then
					end_word()
					words[#words].is_name = true
				end
			end
		end
	end
	end_word()
	return words
end

---Splits a word too long for a row into its characters, codes and letters written as !123 kept whole
---@param word string
---@return string[]
local function split_characters(word)
	local parts, position = {}, 1
	while position <= #word do
		local part = word:match("^[%^~]%d%d", position) or word:match("^[%%!]%d%d%d", position)
			or word:match("^[%z\1-\127\194-\244][\128-\191]*", position) or word:sub(position, position)
		parts[#parts + 1] = part
		position = position + #part
	end
	return parts
end

---@param line ChatLine
---@param style ChatTextStyle
---@return ChatTextRow[]
function ChatText.Layout(line, style)
	---@type ChatTextRow[]
	local rows = {}
	local row, x, run
	-- The colour and font set so far: each run is drawn by itself and starts with them
	local colour, font = "", ""

	local function measure(text)
		return get_string_length(text, style.font) * style.scale
	end
	local function new_row()
		row, x, run = { runs = {}, width = 0, line = line }, 0, nil
		rows[#rows + 1] = row
	end
	local function end_run()
		if run then
			x, run = run.x + run.w, nil
		end
	end
	---@param text string
	---@param word table
	---@param force boolean? Even when it doesn't fit
	---@return boolean fits
	local function add_text(text, word, force)
		if run and (run.is_name ~= word.is_name or run.link ~= word.link) then
			end_run()
		end
		local plain = text:gsub("[%^~]%d%d", ""):gsub("%%%d%d%d", "")
		local width = measure((run and run.plain or "") .. plain)
		local start = run and run.x or x
		if start + width > style.width and not force then
			return false
		end
		if not run then
			run = { x = x, w = 0, text = colour .. font, plain = "", is_name = word.is_name, link = word.link }
			row.runs[#row.runs + 1] = run
		end
		run.text, run.plain, run.w = run.text .. text, run.plain .. plain, width
		row.width = run.x + run.w
		line.has_link = line.has_link or word.link ~= nil
		local last = 0
		for at, code in text:gmatch("()(%^%d%d)") do
			colour, last = code, at
		end
		for at, code in text:gmatch("()(%%%d%d%d)") do
			colour = at > last and code or colour
		end
		font = text:match(".*(~%d%d)") or font
		return true
	end

	new_row()
	for _, word in ipairs(split_words(line)) do
		if word.emoji then
			end_run()
			if x + style.emoji > style.width and #row.runs > 0 then
				new_row()
			end
			row.runs[#row.runs + 1] = { x = x, w = style.emoji, emoji = word.emoji }
			x = x + style.emoji + EMOJI_GAP
			row.width = x
		elseif word.space then
			-- A row doesn't start with the space it was broken at
			if #rows == 1 or #row.runs > 0 then
				add_text(word.text, word, true)
			end
		elseif not add_text(word.text, word) then
			if #row.runs > 0 then
				new_row()
			end
			if not add_text(word.text, word) then
				for _, part in ipairs(split_characters(word.text)) do
					if not add_text(part, word) then
						new_row()
						add_text(part, word, true)
					end
				end
			end
		end
	end
	return rows
end

---@param id integer
---@return Color
local function get_client_colour(id)
	if UIElement.clock - colours_read_at > COLOUR_REFRESH then
		colours, colours_read_at = {}, UIElement.clock
	end
	if not colours[id] then
		local colour = get_shader_option(id)
		colours[id] = { colour[1], colour[2], colour[3], 1 }
	end
	return colours[id]
end

---A colour the player picked in the settings, nil when it's left on default
---@param option string
---@return Color?
function ChatText.GetOptionColour(option)
	local id = get_option(option) or 0
	if id < 1 or id >= COLORS.NUM_COLORS then
		return nil
	end
	local key = -id
	if not colours[key] then
		local colour = get_color_info(id)
		colours[key] = { colour.r, colour.g, colour.b, 1 }
	end
	return colours[key]
end

---The colour the client gives a message, before any colours set in its text
---@param row ChatTextRow
---@return Color
function ChatText.GetColour(row)
	local ids = TYPE_COLOURS[row.line.type] or TYPE_COLOURS[MSGTYPE.NONE]
	return get_client_colour(ids[row.line.has_link and 2 or 1])
end

---@param row ChatTextRow
---@param x number
---@param y number
---@param style ChatTextStyle
---@param colour Color
---@param alpha number?
---@param text_colour Color? Replaces the message's own colours
---@param name_colour Color? The same for the name
---@param hovered_link string?
function ChatText.Draw(row, x, y, style, colour, alpha, text_colour, name_colour, hovered_link)
	alpha = alpha or 1
	for _, run in ipairs(row.runs) do
		if run.emoji then
			set_color(1, 1, 1, alpha)
			draw_quad(x + run.x, y + style.emoji_y, style.emoji, style.emoji, ChatEmoji.GetTexture(run.emoji))
		else
			local own
			if run.link and run.link == hovered_link then
				own = get_client_colour(LINK_HOVER_COLOUR)
			elseif run.is_name then
				own = name_colour
			else
				own = text_colour
			end
			local shown = own or colour
			set_color(shown[1], shown[2], shown[3], alpha)
			draw_text_angle_scale(own and run.plain or run.text, x + run.x, y, 0, style.scale, style.font)
		end
	end
end

---What a row has at a place along it
---@param row ChatTextRow
---@param x number From the start of the row
---@return ChatTextRun?
function ChatText.GetRunAt(row, x)
	for _, run in ipairs(row.runs) do
		if x >= run.x and x < run.x + run.w then
			return run
		end
	end
	return nil
end

---Opens a link that was clicked in the chat
---@param run ChatTextRun
function ChatText.OpenLink(run)
	open_url(run.link)
end

return ChatText
