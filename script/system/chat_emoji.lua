---@class ChatEmojiInfo
---@field code string
---@field file string

if (ChatEmoji == nil) then
	---**Chat emojis class**
	---
	---**Version 5.80**
	---* Initial release
	---@class ChatEmoji
	---@field Folder string
	---@field ButtonCode string Emoji displayed on the button that opens the picker
	---@field List ChatEmojiInfo[]
	ChatEmoji = {
		Folder = "../textures/chat/emoji/",
		ButtonCode = ":happy:",
		List = {
			{ code = ":sorry:", file = "Sorry.png" },
			{ code = ":thumbsup2:", file = "Thumbs Up 2.png" },
			{ code = ":thumbsup:", file = "Thumbs Up.png" },
			{ code = ":think:", file = "Thinking.png" },
			{ code = ":thicc:", file = "THICC.png" },
			{ code = ":suprised:", file = "Suprised.png" },
			{ code = ":sleepy:", file = "Sleepy.png" },
			{ code = ":sad:", file = "Sad.png" },
			{ code = ":hype:", file = "Hype.png" },
			{ code = ":happy:", file = "Happy.png" },
			{ code = ":drool:", file = "Drool.png" },
			{ code = ":dab:", file = "Dab.png" },
			{ code = ":cryinglaughing:", file = "Crying Laughing.png" },
			{ code = ":angry:", file = "Angry.png" },
			{ code = ":tbcool:", file = "Cool.png" },
		},
		ver = 5.80
	}
	ChatEmoji.__index = ChatEmoji
end

local COLUMNS = 5
local CELL = 40
local PADDING = 8

---@type table<string, ChatEmojiInfo>
local byCode = {}
for _, emoji in ipairs(ChatEmoji.List) do
	byCode[emoji.code] = emoji
end

---Loaded the first time each is shown and kept, there are only a few
---@type table<ChatEmojiInfo, integer>
local textures = {}

---@param code string
---@return ChatEmojiInfo?
function ChatEmoji.Get(code)
	return byCode[code]
end

---@param emoji ChatEmoji
---@return integer
function ChatEmoji.GetTexture(emoji)
	if (not textures[emoji]) then
		textures[emoji] = load_texture(ChatEmoji.Folder .. emoji.file)
		-- Elements with the same picture unload it with the last of them, unless it's listed here as well
		table.insert(UIElementTextureCache, textures[emoji])
	end
	return textures[emoji]
end

---Size of the picker at a scale of 1
---@return number width
---@return number height
function ChatEmoji.GetPickerSize()
	return COLUMNS * CELL + PADDING * 2, math.ceil(#ChatEmoji.List / COLUMNS) * CELL + PADDING * 2
end

---@param parent UIElement
---@param x number
---@param y number
---@param scale number
---@param onPick fun(emoji: ChatEmojiInfo)
---@param tooltips boolean? Show each emoji's code when the mouse rests on it
---@return UIElement
function ChatEmoji.SpawnPicker(parent, x, y, scale, onPick, tooltips)
	local width, height = ChatEmoji.GetPickerSize()
	local panel = parent:addChild({
		pos = { x, y },
		size = { width * scale, height * scale },
		interactive = true,
		shapeType = ROUNDED,
		rounded = 7 * scale,
		bgColor = TB_MENU_DEFAULT_DARKEST_COLOR,
	})
	-- Light UI mode drops small roundings, but the frame the picker belongs to is always drawn with its own
	panel.shapeType = ROUNDED
	for i, emoji in ipairs(ChatEmoji.List) do
		local cell = panel:addChild({
			pos = {
				(PADDING + (i - 1) % COLUMNS * CELL) * scale,
				(PADDING + math.floor((i - 1) / COLUMNS) * CELL) * scale,
			},
			size = { CELL * scale, CELL * scale },
			interactive = true,
			shapeType = ROUNDED,
			rounded = 5 * scale,
			bgColor = TB_MENU_DEFAULT_DARKEST_COLOR,
			hoverColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
			pressedColor = TB_MENU_DEFAULT_BG_COLOR,
		})
		cell.shapeType = ROUNDED
		cell:addChild({ shift = { 5 * scale, 5 * scale }, bgImage = ChatEmoji.Folder .. emoji.file })
		cell:addMouseUpHandler(function()
			onPick(emoji)
		end)
		if (tooltips) then
			local popup = TBMenu:displayPopup(cell, emoji.code, true)
			popup:moveTo(0, -cell.size.h - popup.size.h - 6)
		end
	end
	return panel
end

return ChatEmoji
