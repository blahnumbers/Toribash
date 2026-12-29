require("system.chat_emoji")

---How a chat view wants its text
---@class ChatTextStyle
---@field font FontId
---@field scale number
---@field width number Rows are wrapped at this
---@field emoji number Emoji are drawn this tall and wide
---@field emojiY number How far below the top of the row they start

---One stretch of a row that looks the same
---@class ChatTextRun
---@field x number From the start of the row
---@field w number
---@field text string? With the color that was set before it
---@field plain string? Without any colors
---@field emoji ChatEmojiInfo?
---@field isName boolean? Part of the name of whoever said it
---@field isMention boolean? The local player's name, said by somebody else
---@field link string? Where it leads

---@class ChatTextRow
---@field runs ChatTextRun[]
---@field width number
---@field line ChatLine

if (ChatText == nil) then
	---**Chat text class**
	---
	---Splits chat messages into rows and displays them, with support for emojis and links
	---
	---**Version 5.80**
	---* Initial release
	---@class ChatText
	ChatText = {
		ver = 5.80
	}
	ChatText.__index = ChatText
end

---Helper functions for **ChatText** class
local ChatTextInternal = {}

---Space after an emoji
local EMOJI_GAP = 2
---Seconds the colors read from the client are used for
local COLOR_REFRESH = 1

---The client's color for each type of message, a shader option; those with a link have their own
local TYPE_COLORS = {
	[MSGTYPE.NONE] = { 24, 24 },
	[MSGTYPE.WHISPER] = { 25, 25 },
	[MSGTYPE.SERVER] = { 26, 27 },
	[MSGTYPE.INGAME] = { 28, 29 },
	[MSGTYPE.ECHO] = { 28, 29 },
	[MSGTYPE.USER] = { 30, 32 },
	[MSGTYPE.PLAYER] = { 31, 32 },
}
local LINK_HOVER_COLOR = 33

---@type table<integer, Color>
local colors = {}
local colorsReadAt = -math.huge

---Where a word that's a link leads, nil if it isn't one
---@param word string
---@return string?
function ChatTextInternal.GetLink(word)
	word = word:gsub("%^%d%d", ""):gsub("%%%d%d%d", "")
	if (word:find("^https?://%w[^%s]*%.[^%s]")) then
		return word
	elseif (word:find("^www%.%w[^%s]*%.[^%s]")) then
		return "http://" .. word
	end
	return nil
end

---Splits a text into the smallest parts a row can be broken between
---@param line ChatLine
---@return table[]
function ChatTextInternal.SplitWords(line)
	local text, words = line.text, {}
	local position, wordStart = 1, nil
	local function endWord()
		if (wordStart) then
			local word = text:sub(wordStart, position - 1)
			words[#words + 1] = { text = word, link = ChatTextInternal.GetLink(word), isMention = wordStart == line.mentionStart or nil }
			wordStart = nil
		end
	end
	while (position <= #text) do
		local character = text:sub(position, position)
		if (position == line.nameEnd + 1 or position - 1 == line.mentionEnd and wordStart == line.mentionStart) then
			endWord()
		elseif (position == line.mentionStart and not (wordStart and ChatTextInternal.GetLink(text:sub(wordStart, position - 1)))) then
			endWord()
		end
		if (character == " ") then
			endWord()
			words[#words + 1] = { text = " ", space = true, isName = position <= line.nameEnd or nil }
			position = position + 1
		else
			local code = character == ":" and position > line.nameEnd and text:match("^:%w+:", position)
			local emoji = code and ChatEmoji.Get(code)
			-- Not inside a link, where the colons belong to the address
			if (emoji and not (wordStart and ChatTextInternal.GetLink(text:sub(wordStart, position - 1)))) then
				endWord()
				words[#words + 1] = { emoji = emoji }
				position = position + #code
			else
				wordStart = wordStart or position
				position = position + 1
				if (position == line.nameEnd + 1) then
					endWord()
					words[#words].isName = true
				elseif (position <= line.nameEnd and text:sub(position, position) == " ") then
					endWord()
					words[#words].isName = true
				end
			end
		end
	end
	endWord()
	return words
end

---Splits a word too long for a row into its characters, codes and letters written as !123 kept whole
---@param word string
---@return string[]
function ChatTextInternal.SplitCharacters(word)
	local parts, position = {}, 1
	while (position <= #word) do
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
	-- The color and font set so far: each run is drawn by itself and starts with them
	local color, font = "", ""

	local function measure(text)
		return get_string_length(text, style.font) * style.scale
	end
	local function newRow()
		row, x, run = { runs = {}, width = 0, line = line }, 0, nil
		rows[#rows + 1] = row
	end
	local function endRun()
		if (run) then
			x, run = run.x + run.w, nil
		end
	end
	---@param text string
	---@param word table
	---@param force boolean? Even when it doesn't fit
	---@return boolean fits
	local function addText(text, word, force)
		if (run and (run.isName ~= word.isName or run.isMention ~= word.isMention or run.link ~= word.link)) then
			endRun()
		end
		local plain = text:gsub("[%^~]%d%d", ""):gsub("%%%d%d%d", "")
		local width = measure((run and run.plain or "") .. plain)
		local start = run and run.x or x
		if (start + width > style.width and not force) then
			return false
		end
		if (not run) then
			run = { x = x, w = 0, text = color .. font, plain = "", isName = word.isName, isMention = word.isMention, link = word.link }
			row.runs[#row.runs + 1] = run
		end
		run.text, run.plain, run.w = run.text .. text, run.plain .. plain, width
		row.width = run.x + run.w
		line.hasLink = line.hasLink or word.link ~= nil
		local last = 0
		for at, code in text:gmatch("()(%^%d%d)") do
			color, last = code, at
		end
		for at, code in text:gmatch("()(%%%d%d%d)") do
			color = at > last and code or color
		end
		font = text:match(".*(~%d%d)") or font
		return true
	end

	newRow()
	for _, word in ipairs(ChatTextInternal.SplitWords(line)) do
		if (word.emoji) then
			endRun()
			if (x + style.emoji > style.width and #row.runs > 0) then
				newRow()
			end
			row.runs[#row.runs + 1] = { x = x, w = style.emoji, emoji = word.emoji }
			x = x + style.emoji + EMOJI_GAP
			row.width = x
		elseif (word.space) then
			-- A row doesn't start with the space it was broken at
			if (#rows == 1 or #row.runs > 0) then
				addText(word.text, word, true)
			end
		elseif (not addText(word.text, word)) then
			if (#row.runs > 0) then
				newRow()
			end
			if (not addText(word.text, word)) then
				for _, part in ipairs(ChatTextInternal.SplitCharacters(word.text)) do
					if (not addText(part, word)) then
						newRow()
						addText(part, word, true)
					end
				end
			end
		end
	end
	return rows
end

---@param id integer
---@return Color
function ChatTextInternal.GetClientColor(id)
	if (UIElement.clock - colorsReadAt > COLOR_REFRESH) then
		colors, colorsReadAt = {}, UIElement.clock
	end
	if (not colors[id]) then
		local color = get_shader_option(id)
		colors[id] = { color[1], color[2], color[3], 1 }
	end
	return colors[id]
end

---A color the player picked in the settings, nil when it's left on default
---@param option string
---@return Color?
function ChatText.GetOptionColor(option)
	local id = get_option(option) or 0
	if (id < 1 or id >= COLORS.NUM_COLORS) then
		return nil
	end
	local key = -id
	if (not colors[key]) then
		local color = get_color_info(id)
		colors[key] = { color.r, color.g, color.b, 1 }
	end
	return colors[key]
end

---The color the client gives a message, before any colors set in its text
---@param row ChatTextRow
---@return Color
function ChatText.GetColor(row)
	local ids = TYPE_COLORS[row.line.type] or TYPE_COLORS[MSGTYPE.NONE]
	return ChatTextInternal.GetClientColor(ids[row.line.hasLink and 2 or 1])
end

---@param row ChatTextRow
---@param x number
---@param y number
---@param style ChatTextStyle
---@param color Color
---@param alpha number?
---@param textColor Color? Replaces the message's own colors
---@param nameColor Color? The same for the name
---@param hoveredLink string?
function ChatText.Draw(row, x, y, style, color, alpha, textColor, nameColor, hoveredLink)
	alpha = alpha or 1
	local showMention = row.line.mentionStart and get_option("chatmentions") ~= 0
	for _, run in ipairs(row.runs) do
		if (run.emoji) then
			set_color(1, 1, 1, alpha)
			draw_quad(x + run.x, y + style.emojiY, style.emoji, style.emoji, ChatEmoji.GetTexture(run.emoji))
		else
			local own
			if (run.link and run.link == hoveredLink) then
				own = ChatTextInternal.GetClientColor(LINK_HOVER_COLOR)
			elseif (run.isName) then
				own = nameColor
			elseif (showMention and run.isMention) then
				own = TB_MENU_DEFAULT_BG_COLOR
			else
				own = textColor
			end
			local shown = own or color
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
		if (x >= run.x and x < run.x + run.w) then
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
