require("toriui.uielement")
require("system.menu_manager")

---@class TBHudButton
---@field button UIElement
---@field shouldBeDisplayed function

if (TBHud == nil) then
	---**Toribash touch HUD class**
	---
	---**Version 5.80**
	---* Moved chat to `chat_touch.lua`, on the same chat manager as the desktop chat
	---* Added emoji
	---
	---**Version 5.74**
	---* Chat command suggestions
	---
	---**Version 5.70**
	---* Added `HookNameUI`, `HookNameChat` and `HookNameCamera` fields to access hook names in a uniform way
	---* Added add camera keyframe button and slightly tweaked camera joystick
	---
	---**Version 5.66**
	---* Added camera mode button
	---* Added free cam joystick controls
	---
	---**Version 5.65**
	---* Added hud option observer to enable/disable UI
	---
	---**Version 5.64**
	---* Fixed wrong cleanup and new message setup after reaching message history limit
	---* Auto hide chat input on new room join
	---* Refresh buttons after hitting `Ready`
	---
	---**Version 5.61**
	---* Added chat tabs and whispers support
	---* Added `HubButtonHolder` field to reference Hub button by Tutorials/Events
	---* Added `GripButtonHolder` field to reference by Tutorials/Events
	---* Added `TutorialHubOverride` function callback to **TBHudInternal**
	---
	---**Version 5.60**
	---* Initial release
	---@class TBHud
	---@field MainElement UIElement
	---@field CommitStepButtonHolder UIElement
	---@field ChatButtonHolder UIElement
	---@field ChatButtonHolderBadge UIElement
	---@field HoldAllButtonHolder UIElement
	---@field GhostButtonHolder UIElement
	---@field GripButtonHolder UIElement
	---@field HubButtonHolder UIElement
	---@field CameraButtonHolder UIElement
	---@field CameraJoystickFreeHolder UIElement
	---@field CameraJoystickSensitivity number
	---@field CameraKeyframeButtonHolder UIElement
	---@field CameraKeyframeEditButtonHolder UIElement
	---@field MiscButtonHolders UIElement[]
	---@field HubHolder UIElement
	---@field HubDynamicButtonsHolder UIElement
	---@field HubDynamicState WorldState
	---@field HubSize UIElementSize
	---@field ChatHolder UIElement
	---@field ChatMiniHolder UIElement
	---@field ChatSize UIElementSize
	---@field ChatTabWidth integer
	---@field ChatActiveTab integer Currently active chat tab id
	---@field ChatMiniMaxMessages integer Maximum number of messages that can be shown in mini chat at a time
	---@field ChatMiniDisplayPeriod number Maximum time in seconds that messages in mini chat will be displayed for
	---@field WorldState WorldState Cached WorldState instance, updated every frame
	---@field ButtonsToRefresh TBHudButton[]
	---@field DefaultButtonColor Color
	---@field DefaultButtonSize number
	---@field DefaultSmallerButtonSize number
	---@field RequiresChatRefresh boolean
	TBHud = {
		Globalid = 1013,
		HubGlobalid = 1014,
		HubSize = { w = 0, h = 0 },
		ChatSize = { w = 0, h = 0},
		ChatTabWidth = 60,
		ChatActiveTab = 0,
		ChatMiniMaxMessages = 10,
		ChatMiniDisplayPeriod = 20,
		ButtonsToRefresh = {},
		MiscButtonHolders = {},
		DefaultButtonSize = math.max(100, WIN_H / 10),
		DeafultSmallerButtonSize = nil,
		DefaultButtonColor = table.clone(TB_MENU_DEFAULT_BG_COLOR),
		RequiresChatRefresh = false,
		SafeAreaOffset = 0,
		HudEnabled = true,
		HudEnableHintDisplayed = false,
		CameraJoystickSensitivity = 0.075,
		StepSingleFrame = false,
		StepSingleFramePause = false,
		HookNameUI = "__tbHudTouchInterface",
		HookNameChat = "__tbHudChatInterface",
		HookNameCamera = "__tbHudFreeCamJoystick",
		__waitingWhisper = false,
		ver = 5.80,
	}
	TBHud.__index = TBHud

	TBHud.DefaultSmallerButtonSize = TBHud.DefaultButtonSize * 0.7
	TBHud.SafeAreaOffset = TBHud.DefaultButtonSize * 3

	---**Mobile hud popup class** \
	---This class provides a uniform solution to display all information popups to users (such as broadcasts, quests, etc).
	---
	---**Version 5.60**
	---* Initial release
	---@class TBHudPopup : UIElement
	---@field Manager UIElement
	---@field Queue TBHudPopup[] Active queue of popups to display
	---@field DefaultDuration number Default popup display duration, in seconds
	---@field PopupActive boolean Whether we currently have a popup displayed to user
	---@field __touchPos Vector2Base
	---@field __touchDelta Vector2Base
	---@field __launchClock number|nil
	---@field __touchClock number|nil
	---@field __duration number
	TBHudPopup = {
		ver = TBHud.ver,
		Queue = {},
		DefaultDuration = 10,
		PopupActive = false
	}
	TBHudPopup.__index = TBHudPopup
	setmetatable(TBHudPopup, UIElement)
end

---Internal subclass for **TBHud** that holds utility functions we won't need elsewhere
---@class TBHudInternal
---@field TutorialHubOverride function|nil Custom function to be executed when a user presses Hub button while in Tutorial/Event mode
---@field ReadyLongPressEnabled boolean Whether `Ready` button long press functionality is enabled
local TBHudInternal = {
	TutorialHubOverride = nil,
	ReadyLongPressEnabled = true,
	PauseLongPressEnabled = true
}

---@class TBHudButton : UIElement
---@field icon UIElement

---Generates a default button for touch interface
---@param holder UIElement
---@param icon ?string
---@param atlasRect ?Rect
---@param imageScale ?number
---@return TBHudButton
function TBHudInternal.generateTouchButton(holder, icon, atlasRect, imageScale)
	local touchButton = holder:addChild({
		shift = { 0, 0 },
		interactive = true,
		bgImage = "../textures/menu/general/buttons/hudtouchbutton.tga",
		imageColor = TBHud.DefaultButtonColor,
		imagePressedColor = TB_MENU_DEFAULT_BG_COLOR_TRANS,
		disableUnload = true
	})
	if (icon ~= nil) then
		local imageScale = imageScale or 1
		local shift = (touchButton.size.w - touchButton.size.w * imageScale) / 2
		local buttonIcon = touchButton:addChild({
			shift = { shift, shift },
			bgImage = icon,
			imageColor = TB_MENU_DEFAULT_BG_COLOR,
			imageAtlas = atlasRect ~= nil,
			---@diagnostic disable-next-line: assign-type-mismatch
			atlas = atlasRect
		})
		buttonIcon:addCustomDisplay(function()
			if (touchButton.hoverState == BTN_DN) then
				buttonIcon.imageColor = TB_MENU_DEFAULT_LIGHTEST_COLOR
			else
				buttonIcon.imageColor = TB_MENU_DEFAULT_BG_COLOR
			end
		end, true)
		touchButton.icon = buttonIcon
	end

	---@diagnostic disable-next-line: return-type-mismatch
	return touchButton
end

---Checks whether current player is participating in a fight
---@return boolean
function TBHudInternal.isPlaying()
	if (TBHud.WorldState.game_type == 0 or players_accept_input()) then
		return true
	end
	if (#QueueList.Cache.Players.Bouts < 2) then
		---Only one player in queue, they can't play
		return false
	end

	if (QueueList.Cache.Players.Bouts[1].isMe or QueueList.Cache.Players.Bouts[2].isMe) then
		return true
	end
	return false
end

---Refreshes `TBHud.ButtonsToRefresh` elements' visibility state depending on their settings
function TBHudInternal.refreshButtons()
	TBHud.WorldState = get_world_state()
	for _, v in pairs(TBHud.ButtonsToRefresh) do
		if (v.shouldBeDisplayed()) then
			if (not v.button:isDisplayed()) then
				v.button:show()
			end
		elseif (v.button:isDisplayed()) then
			v.button:hide()
		end
	end
	if (TBHud.HubHolder:isDisplayed()) then
		TBHud:reloadHubDynamicButtons()
	end
end

---Initializes HUD main elements
function TBHud:init()
	if (self.MainElement ~= nil) then
		return
	end

	---Reload button sizes and area offset on init in case it was triggered by resolution reload
	self.DefaultButtonSize = math.max(100, WIN_H / 10)
	self.DefaultSmallerButtonSize = self.DefaultButtonSize * 0.7
	self.SafeAreaOffset = self.DefaultButtonSize * 3
	self.ChatTabWidth = math.min(60, WIN_H / 10)

	self.MainElement = UIElement:new({
		globalid = self.Globalid,
		pos = { 0, 0 },
		size = { WIN_W, WIN_H }
	})
	self.MainElement:addCustomDisplay(true, function()
		self.WorldState = UIElement.WorldState

		local hudState = TUTORIAL_ISACTIVE and true or (get_option("hud") == 1)
		if (self.HudEnabled ~= hudState) then
			if (hudState == false) then
				self.MainElement:moveTo(WIN_W * 2, 0)
				if (not self.HudEnableHintDisplayed) then
					self.HudEnableHintDisplayed = true
					TBMenu:showStatusMessage(TB_MENU_LOCALIZED.HUDINFODISABLEDTOUCH)
				end
			else
				self.MainElement:moveTo(0, 0)
			end
			self.HudEnabled = hudState
		end
	end)

	self.ButtonsToRefresh = {}

	set_option("feedback", 0)
	set_option("hint", 0)

	self:spawnCommitButton()
	self:spawnGhostButton()
	self:spawnHoldRelaxAllButton()
	self:spawnRewindButton()
	self:spawnPauseButton()
	self:spawnEditButton()
	self:spawnGripButton()
	self:spawnCancelMoveButton()
	self:spawnCameraButtons()

	self:spawnHubButton()
	self.HubSize.w = math.clamp(500, WIN_W * 0.3, WIN_W * 0.4)
	self.HubSize.h = WIN_H
	self:spawnHub()

	self:spawnChatButton()
	self.ChatSize.w = math.clamp(600 + self.ChatTabWidth, WIN_W * 0.45, WIN_W * 0.7)
	self.ChatSize.h = WIN_H
	self:spawnChat()

	TBHudInternal.refreshButtons()
end

function TBHud.Reload()
	if (TBHud.MainElement ~= nil) then
		TBHud.MainElement:kill()
		TBHud.MainElement = nil
		TBHud.ChatHolder = nil
		TBHud.ChatHolderItems = nil
		TBHud.ChatTabHolder = nil
		TBHud.ChatTabItems = nil
		TBHud.ChatMiniHolder = nil
		TBHud.ChatHolderListing = nil
		TBHud.ChatHolderScrollBar = nil
		TBHud.ChatHolderToReload = nil
		TBHud.ChatHolderTopBar = nil
		TBHud.HubHolder = nil
		TBHud.CommitStepButtonHolder = nil
		TBHud.ChatButtonHolder = nil
		TBHud.ChatButtonHolderBadge = nil
		TBHud.HoldAllButtonHolder = nil
		TBHud.GhostButtonHolder = nil
		TBHud.GripButtonHolder = nil
		TBHud.HubButtonHolder = nil
		TBHud.CameraButtonHolder = nil
		TBHud.CameraJoystickFreeHolder = nil
		TBHud.CameraKeyframeButtonHolder = nil
		TBHud.CameraKeyframeEditButtonHolder = nil
		TBHud.MiscButtonHolders = { }
	end

	TBHud:init()
end

---Toggles `Ready` button long press functionality on and off
---@param state boolean
function TBHud.ToggleReadyLongPress(state)
	TBHudInternal.ReadyLongPressEnabled = state
end

---Toggles `Pause` button long press functionality on and off
---@param state boolean
function TBHud.TogglePauseLongPress(state)
	TBHudInternal.PauseLongPressEnabled = state
end

---Spawns commit turn / new game button and its corresponding longpress menu
function TBHud:spawnCommitButton()
	if (self.MainElement == nil) then return end

	local commitStepButtonHolder = self.MainElement:addChild({
		pos = { -self.DefaultButtonSize * 2.2, -self.DefaultButtonSize - self.DefaultSmallerButtonSize * 0.5 },
		size = { self.DefaultButtonSize, self.DefaultButtonSize }
	})
	self.CommitStepButtonHolder = commitStepButtonHolder
	local commitStepButton = TBHudInternal.generateTouchButton(commitStepButtonHolder)

	local clickClock = 0
	commitStepButton:addMouseUpHandler(function()
		if (self.WorldState.replay_mode ~= 0) then
			if (TUTORIAL_ISACTIVE) then
				call_hook("key_up", 32, 44)
			else
				start_new_game(true)
			end
		else
			step_game(self.WorldState.game_type == 0 and (TBHudInternal.ReadyLongPressEnabled and self.StepSingleFrame))
			commitStepButtonHolder:hide()
		end
		clickClock = 0
		TBHudInternal.refreshButtons()
	end)
	commitStepButton:addMouseDownHandler(function()
		if (self.WorldState.replay_mode == 0 and self.WorldState.game_type == 0) then
			clickClock = os.clock_real()
		end
	end)

	local commitStepButtonText = commitStepButton:addChild({
		shift = { commitStepButton.size.w / 6, commitStepButton.size.h / 2.6 },
		shapeType = ROUNDED,
		rounded = 4,
		bgColor = TB_MENU_DEFAULT_BG_COLOR
	})

	---@param text string
	local setCommitStepButtonText = function(text)
		commitStepButtonText.size.w = commitStepButton.size.w
		commitStepButtonText:addAdaptedText(text, nil, nil, 4, nil, 0.6)
		commitStepButtonText.size.w = math.min(commitStepButtonText.size.w, get_string_length(commitStepButtonText.dispstr[1], commitStepButtonText.textFont) * commitStepButtonText.textScale + 20)
		commitStepButtonText:moveTo((commitStepButton.size.w - commitStepButtonText.size.w) / 2)
	end
	setCommitStepButtonText(TB_MENU_LOCALIZED.MOBILEHUDREADY)

	commitStepButton:addCustomDisplay(function()
			if (self.WorldState.game_type == 0 and self.WorldState.replay_mode ~= 0) then
				if (commitStepButtonText.str ~= TB_MENU_LOCALIZED.MOBILEHUDNEWGAME) then
					setCommitStepButtonText(TB_MENU_LOCALIZED.MOBILEHUDNEWGAME)
				end
			elseif (commitStepButtonText.str ~= TB_MENU_LOCALIZED.MOBILEHUDREADY) then
				setCommitStepButtonText(TB_MENU_LOCALIZED.MOBILEHUDREADY)
			end
			if (TBHudInternal.ReadyLongPressEnabled and clickClock > 0 and UIElement.clock - clickClock > UIElement.longPressDuration) then
				disable_mouse_camera_movement()
				play_haptics(0.2, HAPTICS.IMPACT)
				clickClock = 0
				local optionsHolder = commitStepButtonHolder:addChild({
					pos = { -commitStepButton.size.w * 1.8, -commitStepButton.size.h * 2 },
					size = { commitStepButton.size.w * 2.6, commitStepButton.size.h * 0.9 },
					bgColor = TB_MENU_DEFAULT_BG_COLOR_TRANS,
					shapeType = ROUNDED,
					rounded = 5
				})
				---Setup invisible element that would kill our object on mouse up event
				local optionsKiller = optionsHolder:addChild({
					pos = { -WIN_W * 2, -WIN_H * 2 },
					size = { WIN_W * 4, WIN_H * 4 },
					interactive = true
				})
				optionsKiller.hoverState = BTN_DN
				optionsKiller:addMouseUpHandler(function() optionsHolder:kill() enable_mouse_camera_movement() end)

				local stepSingleFrameButton = optionsHolder:addChild({
					pos = { 2, 2 },
					size = { optionsHolder.size.w - 4, (optionsHolder.size.h - 6) / 2 },
					interactive = true,
					bgColor = TB_MENU_DEFAULT_BG_COLOR,
					pressedColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
					hoverThrough = true,
					clickThrough = true
				}, true)
				stepSingleFrameButton:addCustomDisplay(function()
					if (not (
						MOUSE_X >= stepSingleFrameButton.pos.x and MOUSE_X <= stepSingleFrameButton.pos.x + stepSingleFrameButton.size.w and
						MOUSE_Y >= stepSingleFrameButton.pos.y and MOUSE_Y <= stepSingleFrameButton.pos.y + stepSingleFrameButton.size.h)) then
						stepSingleFrameButton.hoverState = BTN_NONE
					end
				end, true)
				stepSingleFrameButton:addChild({
					shift = { 10, 3 }
				}):addAdaptedText(self.StepSingleFrame and TB_MENU_LOCALIZED.HUDSTEPFRAMEFULL or TB_MENU_LOCALIZED.HUDSTEPFRAMESINGLE, nil, nil, FONTS.LMEDIUM, nil, 0.7)
				stepSingleFrameButton:addMouseMoveHandler(function()
					if (stepSingleFrameButton.hoverState ~= BTN_DN) then
						play_haptics(0.6, HAPTICS.SELECTION)
					end
					stepSingleFrameButton.hoverState = BTN_DN
				end)
				stepSingleFrameButton:addMouseUpHandler(function()
					step_game(self.StepSingleFrame)
				end)

				local stepSingleFrameButtonToggle = optionsHolder:addChild({
					pos = { stepSingleFrameButton.shift.x, stepSingleFrameButton.shift.y * 2 + stepSingleFrameButton.size.h },
					size = { stepSingleFrameButton.size.w, stepSingleFrameButton.size.h },
					interactive = true,
					bgColor = TB_MENU_DEFAULT_BG_COLOR,
					pressedColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
					hoverThrough = true,
					clickThrough = true
				}, true)
				stepSingleFrameButtonToggle:addCustomDisplay(function()
					if (not (
						MOUSE_X >= stepSingleFrameButtonToggle.pos.x and MOUSE_X <= stepSingleFrameButtonToggle.pos.x + stepSingleFrameButtonToggle.size.w and
						MOUSE_Y >= stepSingleFrameButtonToggle.pos.y and MOUSE_Y <= stepSingleFrameButtonToggle.pos.y + stepSingleFrameButtonToggle.size.h)) then
							stepSingleFrameButtonToggle.hoverState = BTN_NONE
					end
				end, true)
				local iconScale = stepSingleFrameButtonToggle.size.h * 0.5
				TBMenu:showTextWithImage(stepSingleFrameButtonToggle:addChild({ shift = { 10, 3 } }), TB_MENU_LOCALIZED.HUDSTEPSINGLETOGGLE, FONTS.LMEDIUM, iconScale, self.StepSingleFrame and "../textures/menu/general/buttons/checkmark.tga" or "../textures/menu/general/buttons/crosswhite.tga", { maxTextScale = 0.7 })
				stepSingleFrameButtonToggle:addMouseMoveHandler(function()
					if (stepSingleFrameButtonToggle.hoverState ~= BTN_DN) then
						play_haptics(0.6, HAPTICS.SELECTION)
					end
					stepSingleFrameButtonToggle.hoverState = BTN_DN
				end)
				stepSingleFrameButtonToggle:addMouseUpHandler(function()
					self.StepSingleFrame = not self.StepSingleFrame
				end)
			end
		end)

	-- This button shouldn't always be available, attach a handler for it
	table.insert(self.ButtonsToRefresh, {
		button = commitStepButtonHolder,
		shouldBeDisplayed = TBHudInternal.isPlaying
	})
end

function TBHud.ResetCameraButtonPositions()
	TBHud.CameraButtonHolder:moveTo(TBHud.DefaultSmallerButtonSize * 1.7, -TBHud.DefaultSmallerButtonSize * 1.5)
	TBHud.CameraJoystickFreeHolder:moveTo(TBHud.DefaultSmallerButtonSize * 2.35, -TBHud.DefaultSmallerButtonSize * 3.8)
end

function TBHud:spawnCameraButtons()
	if (self.MainElement == nil) then return end

	local cameraButtonHolder = self.MainElement:addChild({
		pos = { self.DefaultSmallerButtonSize * 1.7, -self.DefaultSmallerButtonSize * 1.5 },
		size = { self.DefaultSmallerButtonSize, self.DefaultSmallerButtonSize }
	})
	self.CameraButtonHolder = cameraButtonHolder
	local cameraButton = TBHudInternal.generateTouchButton(cameraButtonHolder, "../textures/menu/general/buttons/camera.tga")

	local cameraKeyframeButtonHolder = self.MainElement:addChild({
		pos = { self.DefaultSmallerButtonSize * 1.05, -self.DefaultSmallerButtonSize * 2.6 },
		size = { self.DefaultSmallerButtonSize, self.DefaultSmallerButtonSize }
	})
	self.CameraKeyframeButtonHolder = cameraKeyframeButtonHolder
	local cameraKeyframeButton = TBHudInternal.generateTouchButton(cameraKeyframeButtonHolder, "../textures/menu/general/buttons/keyframenew.tga")
	cameraKeyframeButton:addMouseUpHandler(function()
			save_camera_keyframe()
		end)

	local cameraKeyframeEditButtonHolder = self.MainElement:addChild({
		pos = { self.DefaultSmallerButtonSize * 2.35, -self.DefaultSmallerButtonSize * 2.6 },
		size = { self.DefaultSmallerButtonSize, self.DefaultSmallerButtonSize }
	})
	self.CameraKeyframeEditButtonHolder = cameraKeyframeEditButtonHolder
	local cameraKeyframeEditButton = TBHudInternal.generateTouchButton(cameraKeyframeEditButtonHolder, "../textures/menu/general/buttons/keyframeedit.tga")
	cameraKeyframeEditButton:hide()

	local clickClock = 0
	cameraButton:addMouseDownHandler(function() clickClock = os.clock_real() end)
	cameraButton:addMouseUpHandler(function()
		clickClock = 0
		if (get_camera_mode() ~= CAMERA_MODE.DEFAULT) then
			set_camera_mode(CAMERA_MODE.DEFAULT)
			return
		end
		runCmd("zp " .. (self.WorldState.selected_player + 1) % self.WorldState.num_players)
		enable_mouse_camera_movement()
	end)
	cameraButton:addCustomDisplay(function()
		if (not TUTORIAL_ISACTIVE and self.WorldState.replay_mode ~= 0 and not self.CameraKeyframeButtonHolder:isDisplayed()) then
			self.CameraKeyframeButtonHolder:show()
		elseif ((TUTORIAL_ISACTIVE or self.WorldState.replay_mode == 0) and self.CameraKeyframeButtonHolder:isDisplayed()) then
			self.CameraKeyframeButtonHolder:hide()
			self.CameraKeyframeEditButtonHolder:hide()
		end

		if (clickClock > 0 and UIElement.clock - clickClock > UIElement.longPressDuration) then
			disable_mouse_camera_movement()
			play_haptics(0.2, HAPTICS.IMPACT)
			clickClock = 0
			local optionsHolder = cameraButtonHolder:addChild({
				pos = { 0, -cameraButton.size.h * 3.6 },
				size = { cameraButton.size.w * 3, cameraButton.size.h * 2.5 },
				bgColor = TB_MENU_DEFAULT_BG_COLOR_TRANS,
				shapeType = ROUNDED,
				rounded = 5
			})
			---Setup invisible element that would kill our object on mouse up event
			local optionsKiller = optionsHolder:addChild({
				pos = { -WIN_W * 2, -WIN_H * 2 },
				size = { WIN_W * 4, WIN_H * 4 },
				interactive = true
			})
			optionsKiller.hoverState = BTN_DN
			optionsKiller:addMouseUpHandler(function() optionsHolder:kill() enable_mouse_camera_movement() end)

			local cameraButtons = {
				{ name = TB_MENU_LOCALIZED.CAMERAUKE, mode = CAMERA_MODE.UKE },
				{ name = TB_MENU_LOCALIZED.CAMERATORI, mode = CAMERA_MODE.TORI },
				{ name = TB_MENU_LOCALIZED.CAMERAFREE, mode = CAMERA_MODE.FREE },
				{ name = TB_MENU_LOCALIZED.CAMERADEFAULT, mode = CAMERA_MODE.DEFAULT }
			}
			local buttonHeight = (optionsHolder.size.h - 2) / #cameraButtons
			local activeMode = get_camera_mode()
			for i, v in pairs(cameraButtons) do
				local button = optionsHolder:addChild({
					pos = { 2, 2 + (i - 1) * buttonHeight },
					size = { optionsHolder.size.w - 4, buttonHeight - 2 },
					interactive = true,
					bgColor = TB_MENU_DEFAULT_BG_COLOR,
					pressedColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
					inactiveColor = TB_MENU_DEFAULT_INACTIVE_COLOR_DARK,
					hoverThrough = true,
					clickThrough = true
				}, true)
				button:addAdaptedText(v.name, nil, nil, FONTS.LMEDIUM, nil, 0.7)
				if (activeMode == v.mode) then
					button:deactivate()
				else
					button:addCustomDisplay(function()
						if (not (
							MOUSE_X >= button.pos.x and MOUSE_X <= button.pos.x + button.size.w and
							MOUSE_Y >= button.pos.y and MOUSE_Y <= button.pos.y + button.size.h)) then
							button.hoverState = BTN_NONE
						end
					end, true)
					button:addMouseMoveHandler(function()
						if (button.hoverState ~= BTN_DN) then
							play_haptics(0.6, HAPTICS.SELECTION)
						end
						button.hoverState = BTN_DN
					end)
					button:addMouseUpHandler(function() set_camera_mode(v.mode) end)
				end
			end
		end
	end)
	local cameraFreeJoystickHolder = self.MainElement:addChild({
		pos = { self.DefaultSmallerButtonSize * 2.35, -self.DefaultSmallerButtonSize * 3.8 },
		size = { self.DefaultSmallerButtonSize * 2.25, self.DefaultSmallerButtonSize * 2.25 }
	})
	self.CameraJoystickFreeHolder = cameraFreeJoystickHolder
	local cameraJoystickBackground = TBHudInternal.generateTouchButton(cameraFreeJoystickHolder)
	cameraJoystickBackground:deactivate()
	local cameraJoystick = cameraJoystickBackground:addChild({
		shift = { self.DefaultSmallerButtonSize * 0.6, self.DefaultSmallerButtonSize * 0.6 },
		interactive = true,
		bgColor = TB_MENU_DEFAULT_BG_COLOR,
		pressedColor = TB_MENU_DEFAULT_DARKER_COLOR,
		shapeType = ROUNDED,
		rounded = cameraJoystickBackground.size.w
	})

	local defaultPos = table.clone(cameraJoystick.shift)
	local joystickOffset = cameraJoystick.size.w / 2
	local joystickBackgroundHalfWidth = cameraJoystickBackground.size.w / 2
	local joystickMaxMagnitude = cameraJoystickBackground.size.w / 3
	local joystickVector = Vector2.New()
	local mouseDownPosition = { x = 0, y = 0 }

	local function onJoystickUp()
		if (defaultPos ~= nil) then
			cameraJoystick:moveTo(defaultPos.x, defaultPos.y)
		end
		joystickVector.x = 0
		joystickVector.y = 0
		remove_hooks(TBHud.HookNameCamera)
		enable_mouse_camera_movement()
	end
	cameraJoystick:addMouseUpHandler(onJoystickUp)
	cameraJoystick:addMouseUpOutsideHandler(onJoystickUp)

	---@param cameraPos Vector3Base
	---@param cameraLookat Vector3Base
	---@return Vector3
	---@return Vector3
	---@return Vector3
	local function getCameraVectors(cameraPos, cameraLookat)
		local front = Vector3.New(
			cameraLookat.x - cameraPos.x,
			cameraLookat.y - cameraPos.y,
			cameraLookat.z - cameraPos.z
		)
		local side = Vector3.New(front.y, -front.x):normalize()
		local up = front:cross(side):normalize()
		return front, side, up
	end

	cameraJoystick:addMouseDownHandler(function()
			disable_mouse_camera_movement()
			mouseDownPosition = cameraJoystick:getLocalPos(MOUSE_X, MOUSE_Y)
			mouseDownPosition.x = mouseDownPosition.x - joystickOffset
			mouseDownPosition.y = mouseDownPosition.y - joystickOffset

			add_hook("touch_fingermotion_ignore", TBHud.HookNameCamera, function() return 1 end)
			add_hook("camera", TBHud.HookNameCamera, function()
					local cameraInfo = get_camera_info()
					local cameraPos = Vector3.New(cameraInfo.pos.x, cameraInfo.pos.y, cameraInfo.pos.z)
					local cameraLookat = Vector3.New(cameraInfo.lookat.x, cameraInfo.lookat.y, cameraInfo.lookat.z)
					local _, side, up = getCameraVectors(cameraPos, cameraInfo.lookat)
					local moveSpeed = self.CameraJoystickSensitivity * UIElement.frameScale
					local moveVector = side:multiply(-joystickVector.x * moveSpeed):add(up:multiply(-joystickVector.y * moveSpeed))
					local newPos = cameraPos:add(moveVector)
					local newLookat = cameraLookat:add(moveVector)
					set_camera_lookat(newLookat.x, newLookat.y, newLookat.z)
					set_camera_pos(newPos.x, newPos.y, newPos.z)
				end)
		end)
	cameraJoystick:addMouseMoveHandler(function()
			if (cameraJoystick.hoverState == BTN_DN) then
				local mousePos = cameraJoystickBackground:getLocalPos(MOUSE_X - mouseDownPosition.x, MOUSE_Y - mouseDownPosition.y)
				joystickVector.x = joystickBackgroundHalfWidth - mousePos.x
				joystickVector.y = joystickBackgroundHalfWidth - mousePos.y
				local magnitude = math.sqrt(joystickVector.x * joystickVector.x + joystickVector.y * joystickVector.y)
				if magnitude > joystickMaxMagnitude then
					local scaleFactor = joystickMaxMagnitude / magnitude
					joystickVector.x = joystickVector.x * scaleFactor
					joystickVector.y = joystickVector.y * scaleFactor
				end
				mousePos.x = joystickBackgroundHalfWidth - joystickVector.x - joystickOffset
				mousePos.y = joystickBackgroundHalfWidth - joystickVector.y - joystickOffset
				if (mousePos.x < 0) then
					mousePos.x = mousePos.x - cameraJoystickBackground.size.w
				end
				if (mousePos.y < 0) then
					mousePos.y = mousePos.y - cameraJoystickBackground.size.h
				end
				joystickVector = joystickVector:multiply(1 / joystickBackgroundHalfWidth)
				cameraJoystick:moveTo(mousePos.x, mousePos.y)
			end
		end)

	cameraFreeJoystickHolder:addCustomDisplay(true, function()
			local cameraMode = get_camera_mode()
			if (cameraMode == CAMERA_MODE.FREE and not cameraJoystickBackground:isDisplayed()) then
				cameraJoystickBackground:show()
				cameraKeyframeEditButton:hide()
			elseif (cameraMode ~= CAMERA_MODE.FREE and cameraJoystickBackground:isDisplayed()) then
				cameraJoystickBackground:hide()
			end
		end)
end

function TBHud:spawnGhostButton()
	if (self.MainElement == nil) then return end

	local ghostButtonHolder = self.MainElement:addChild({
		pos = { -self.DefaultButtonSize * 3.1, -self.DefaultSmallerButtonSize * 1.5 },
		size = { self.DefaultSmallerButtonSize, self.DefaultSmallerButtonSize }
	})
	self.GhostButtonHolder = ghostButtonHolder
	local ghostButton = TBHudInternal.generateTouchButton(ghostButtonHolder, "../textures/menu/general/buttons/ghost.tga")

	ghostButtonHolder:addCustomDisplay(true, function()
		local shouldBeDisplayed = TBHud.WorldState.replay_mode == 0 and is_game_frozen() == 1
		if (shouldBeDisplayed and not ghostButton:isDisplayed()) then
			ghostButton:show()
		elseif (not shouldBeDisplayed and ghostButton:isDisplayed()) then
			ghostButton:hide()
		end
	end)
	ghostButton:addMouseUpHandler(function()
			local ghost_mode = get_ghost()
			if (self.WorldState.selected_player == -1) then
				if (ghost_mode == 2) then
					set_ghost(0)
					return
				end
				set_ghost(2)
				return
			end
			set_ghost((ghost_mode + 1) % 3)
		end)
end

function TBHud:spawnHoldRelaxAllButton()
	if (self.MainElement == nil) then return end

	local holdRelaxAllButtonHolder = self.MainElement:addChild({
		pos = { -self.DefaultButtonSize * 2.9, -self.DefaultSmallerButtonSize * 2.7 },
		size = { self.DefaultSmallerButtonSize, self.DefaultSmallerButtonSize }
	})
	self.HoldAllButtonHolder = holdRelaxAllButtonHolder

	local holdAll = false
	local holdRelaxAllButton = TBHudInternal.generateTouchButton(holdRelaxAllButtonHolder)
	local relaxAllText = holdRelaxAllButton:addChild({
		shift = { 5, holdRelaxAllButton.size.h / 3 },
		shapeType = ROUNDED,
		rounded = 4,
		bgColor = TB_MENU_DEFAULT_BG_COLOR
	})
	relaxAllText:addAdaptedText(TB_MENU_LOCALIZED.MOBILEHUDRELAXALL, nil, nil, FONTS.LMEDIUM, nil, 0.5)
	local holdAllText = holdRelaxAllButton:addChild({
		shift = { 5, holdRelaxAllButton.size.h / 3 },
		shapeType = ROUNDED,
		rounded = 4,
		bgColor = TB_MENU_DEFAULT_BG_COLOR
	})
	holdAllText:addAdaptedText(TB_MENU_LOCALIZED.MOBILEHUDHOLDALL, nil, nil, FONTS.LMEDIUM, nil, 0.5)
	holdRelaxAllButton:addMouseUpHandler(function()
		-- Every joint, a mod's extra joints too
		local player = self.WorldState.selected_player
		local ok, jointCount = pcall(get_num_joints, player)
		for joint = 0, (ok and jointCount or 20) - 1 do
			set_joint_state(player, joint, holdAll and JOINT_STATE.HOLD or JOINT_STATE.RELAX, true)
		end
	end)
	local function toggleButtonsDisplay(state)
		if (state == holdAll) then return end
		holdAll = state
		holdAllText:setVisible(holdAll)
		relaxAllText:setVisible(not holdAll)
	end
	toggleButtonsDisplay(true)
	holdRelaxAllButtonHolder:addCustomDisplay(true, function()
		local shouldBeDisplayed = players_accept_input()
		if (shouldBeDisplayed and not holdRelaxAllButton:isDisplayed()) then
			holdRelaxAllButton:show()
		elseif (not shouldBeDisplayed and holdRelaxAllButton:isDisplayed()) then
			holdRelaxAllButton:hide()
		end
		if (holdRelaxAllButton:isDisplayed() and self.WorldState.selected_player > -1) then
			for _, v in pairs(JOINTS) do
				if (get_joint_info(self.WorldState.selected_player, v).state == JOINT_STATE.HOLD) then
					toggleButtonsDisplay(false)
					break
				end
				toggleButtonsDisplay(true)
			end
		end
	end)
end

function TBHud:spawnRewindButton()
	if (self.MainElement == nil) then return end

	local rewindButtonHolder = self.MainElement:addChild({
		pos = { -self.DefaultButtonSize * 1.2, -self.DefaultSmallerButtonSize * 2.7 },
		size = { self.DefaultSmallerButtonSize, self.DefaultSmallerButtonSize }
	})
	table.insert(self.MiscButtonHolders, rewindButtonHolder)
	local rewindButton = TBHudInternal.generateTouchButton(rewindButtonHolder, "../textures/menu/general/buttons/reload.tga", nil, 0.8)
	rewindButton:addMouseUpHandler(function()
		if (TUTORIAL_ISACTIVE) then
			call_hook("key_up", 114, 21)
		else
			rewind_replay()
		end
	end)
	table.insert(self.ButtonsToRefresh, {
		button = rewindButtonHolder,
		shouldBeDisplayed = function() return self.WorldState.game_type == 0 end
	})
end

function TBHud:spawnPauseButton()
	if (self.MainElement == nil) then return end

	local pauseButtonHolder = self.MainElement:addChild({
		pos = { -self.DefaultButtonSize * 2.05, -self.DefaultSmallerButtonSize * 3.15 },
		size = { self.DefaultSmallerButtonSize, self.DefaultSmallerButtonSize }
	})
	table.insert(self.MiscButtonHolders, pauseButtonHolder)
	local pauseButton = TBHudInternal.generateTouchButton(pauseButtonHolder, "../textures/menu/general/buttons/playpause.tga", { x = 0, y = 0, w = 128, h = 128 }, 0.8)
	local clickClock = 0
	pauseButton:addMouseDownHandler(function()
		clickClock = os.clock_real()
	end)
	pauseButton:addMouseUpHandler(function()
		clickClock = 0
		if (TUTORIAL_ISACTIVE) then
			call_hook("key_up", 112, 19)
		else
			toggle_game_pause(self.StepSingleFramePause)
		end
	end)
	table.insert(self.ButtonsToRefresh, {
		button = pauseButtonHolder,
		shouldBeDisplayed = function() return self.WorldState.game_type == 0 and self.WorldState.replay_mode > 0 end
	})
	pauseButtonHolder:addCustomDisplay(true, function()
			local gamePaused = is_game_paused()
			pauseButton.icon.atlas.x = gamePaused and (self.StepSingleFramePause and pauseButton.icon.atlas.w * 2 or 0) or pauseButton.icon.atlas.w
			if (gamePaused and (not TUTORIAL_ISACTIVE or TBHudInternal.PauseLongPressEnabled)) then
				if (clickClock > 0 and UIElement.clock - clickClock > UIElement.longPressDuration) then
					disable_mouse_camera_movement()
					play_haptics(0.2, HAPTICS.IMPACT)
					clickClock = 0
					local optionsHolder = pauseButtonHolder:addChild({
						pos = { -self.DefaultButtonSize * 1.3 - self.DefaultSmallerButtonSize * 0.5, -self.DefaultButtonSize - self.DefaultSmallerButtonSize },
						size = { self.DefaultButtonSize * 2.6, self.DefaultButtonSize * 0.9 },
						bgColor = TB_MENU_DEFAULT_BG_COLOR_TRANS,
						shapeType = ROUNDED,
						rounded = 5
					})
					---Setup invisible element that would kill our object on mouse up event
					local optionsKiller = optionsHolder:addChild({
						pos = { -WIN_W * 2, -WIN_H * 2 },
						size = { WIN_W * 4, WIN_H * 4 },
						interactive = true
					})
					optionsKiller.hoverState = BTN_DN
					optionsKiller:addMouseUpHandler(function() optionsHolder:kill() enable_mouse_camera_movement() end)

					local stepSingleFrameButton = optionsHolder:addChild({
						pos = { 2, 2 },
						size = { optionsHolder.size.w - 4, (optionsHolder.size.h - 6) / 2 },
						interactive = true,
						bgColor = TB_MENU_DEFAULT_BG_COLOR,
						pressedColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
						hoverThrough = true,
						clickThrough = true
					}, true)
					stepSingleFrameButton:addCustomDisplay(function()
						if (not (
							MOUSE_X >= stepSingleFrameButton.pos.x and MOUSE_X <= stepSingleFrameButton.pos.x + stepSingleFrameButton.size.w and
							MOUSE_Y >= stepSingleFrameButton.pos.y and MOUSE_Y <= stepSingleFrameButton.pos.y + stepSingleFrameButton.size.h)) then
							stepSingleFrameButton.hoverState = BTN_NONE
						end
					end, true)
					stepSingleFrameButton:addChild({
						shift = { 10, 3 }
					}):addAdaptedText(self.StepSingleFramePause and TB_MENU_LOCALIZED.HUDRESUMEREPLAY or TB_MENU_LOCALIZED.HUDSTEPFRAMESINGLE, nil, nil, FONTS.LMEDIUM, nil, 0.7)
					stepSingleFrameButton:addMouseMoveHandler(function()
						if (stepSingleFrameButton.hoverState ~= BTN_DN) then
							play_haptics(0.6, HAPTICS.SELECTION)
						end
						stepSingleFrameButton.hoverState = BTN_DN
					end)
					stepSingleFrameButton:addMouseUpHandler(function()
						toggle_game_pause(not self.StepSingleFramePause)
					end)

					local stepSingleFrameButtonToggle = optionsHolder:addChild({
						pos = { stepSingleFrameButton.shift.x, stepSingleFrameButton.shift.y * 2 + stepSingleFrameButton.size.h },
						size = { stepSingleFrameButton.size.w, stepSingleFrameButton.size.h },
						interactive = true,
						bgColor = TB_MENU_DEFAULT_BG_COLOR,
						pressedColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
						hoverThrough = true,
						clickThrough = true
					}, true)
					stepSingleFrameButtonToggle:addCustomDisplay(function()
						if (not (
							MOUSE_X >= stepSingleFrameButtonToggle.pos.x and MOUSE_X <= stepSingleFrameButtonToggle.pos.x + stepSingleFrameButtonToggle.size.w and
							MOUSE_Y >= stepSingleFrameButtonToggle.pos.y and MOUSE_Y <= stepSingleFrameButtonToggle.pos.y + stepSingleFrameButtonToggle.size.h)) then
								stepSingleFrameButtonToggle.hoverState = BTN_NONE
						end
					end, true)
					local iconScale = stepSingleFrameButtonToggle.size.h * 0.5
					TBMenu:showTextWithImage(stepSingleFrameButtonToggle:addChild({ shift = { 10, 3 } }), TB_MENU_LOCALIZED.HUDSTEPSINGLETOGGLE, FONTS.LMEDIUM, iconScale, self.StepSingleFramePause and "../textures/menu/general/buttons/checkmark.tga" or "../textures/menu/general/buttons/crosswhite.tga", { maxTextScale = 0.7 })
					stepSingleFrameButtonToggle:addMouseMoveHandler(function()
						if (stepSingleFrameButtonToggle.hoverState ~= BTN_DN) then
							play_haptics(0.6, HAPTICS.SELECTION)
						end
						stepSingleFrameButtonToggle.hoverState = BTN_DN
					end)
					stepSingleFrameButtonToggle:addMouseUpHandler(function()
						self.StepSingleFramePause = not self.StepSingleFramePause
					end)
				end
			end
		end)
end

function TBHudInternal.editGame()
	edit_game()
	TBHudInternal.refreshButtons()
end

function TBHud:spawnEditButton()
	if (self.MainElement == nil) then return end

	local editButtonHolder = self.MainElement:addChild({
		pos = { -self.DefaultButtonSize * 2.9, -self.DefaultSmallerButtonSize * 2.7 },
		size = { self.DefaultSmallerButtonSize, self.DefaultSmallerButtonSize }
	})
	table.insert(self.MiscButtonHolders, editButtonHolder)
	local editButton = TBHudInternal.generateTouchButton(editButtonHolder, "../textures/menu/general/buttons/edit.tga", nil, 0.6)
	editButton:addMouseUpHandler(function()
		if (TUTORIAL_ISACTIVE) then
			call_hook("key_up", 101, 8)
			TBHudInternal.refreshButtons()
		else
			TBHudInternal.editGame()
		end
	end)
	table.insert(self.ButtonsToRefresh, {
		button = editButtonHolder,
		shouldBeDisplayed = function() return self.WorldState.game_type == 0 and self.WorldState.replay_mode > 0 end
	})
end

function TBHud:spawnCancelMoveButton()
	if (self.MainElement == nil) then return end

	local cancelMoveButtonHolder = self.MainElement:addChild({
		pos = { -self.DefaultButtonSize * 1.2, -self.DefaultSmallerButtonSize * 2.7 },
		size = { self.DefaultSmallerButtonSize, self.DefaultSmallerButtonSize }
	})
	local cancelMoveButton = TBHudInternal.generateTouchButton(cancelMoveButtonHolder, "../textures/menu/general/buttons/undo.tga", nil, 0.6)
	cancelMoveButton:addMouseHandlers(undo_move_changes)
	table.insert(self.ButtonsToRefresh, {
		button = cancelMoveButtonHolder,
		shouldBeDisplayed = function()
			return players_accept_input() and self.WorldState.game_type == 1 and self.WorldState.replay_mode == 0 and TBHudInternal.isPlaying()
		end
	})
end

function TBHud:spawnGripButton()
	if (self.MainElement == nil) then return end

	local gripButtonHolder = self.MainElement:addChild({
		pos = { -self.DefaultButtonSize * 2.05, -self.DefaultSmallerButtonSize * 3.15 },
		size = { self.DefaultSmallerButtonSize, self.DefaultSmallerButtonSize }
	})
	self.GripButtonHolder = gripButtonHolder
	local gripButton = TBHudInternal.generateTouchButton(gripButtonHolder, "../textures/menu/general/buttons/grip.tga", nil, 0.8)
	gripButton:addMouseUpHandler(function()
			if (self.WorldState.selected_player == -1) then return end
			local gripState = 1 - math.max(
				get_grip_info(self.WorldState.selected_player, BODYPARTS.L_HAND),
				get_grip_info(self.WorldState.selected_player, BODYPARTS.R_HAND)
			)
			set_grip_info(self.WorldState.selected_player, BODYPARTS.L_HAND, gripState)
			set_grip_info(self.WorldState.selected_player, BODYPARTS.R_HAND, gripState)

			--We also need to manually reset ghost as set_grip_info doesn't do that
			local ghost_mode = get_ghost()
			if (ghost_mode ~= 0) then
				set_ghost(0)
				set_ghost(ghost_mode)
			end
		end)

	gripButtonHolder:addCustomDisplay(true, function()
			local shouldBeDisplayed = players_accept_input()
			if (shouldBeDisplayed and not gripButton:isDisplayed()) then
				gripButton:show()
			elseif (not shouldBeDisplayed and gripButton:isDisplayed()) then
				gripButton:hide()
			end
		end)
end

---Sets the `TutorialHubOverride` function or resets it
---@param func function|nil
function TBHud.SetTutorialHubOverride(func)
	TBHudInternal.TutorialHubOverride = func
end

function TBHud:spawnHubButton()
	if (self.MainElement == nil) then return end

	local settingsButtonHolder = self.MainElement:addChild({
		pos = { -self.DefaultSmallerButtonSize * 1.4, -self.DefaultSmallerButtonSize * 1.5 },
		size = { self.DefaultSmallerButtonSize, self.DefaultSmallerButtonSize }
	})
	self.HubButtonHolder = settingsButtonHolder
	TBHudInternal.generateTouchButton(settingsButtonHolder, "../textures/menu/general/buttons/options.tga"):addMouseUpHandler(function()
		if (TUTORIAL_ISACTIVE) then
			if (TBHudInternal.TutorialHubOverride ~= nil) then
				TBHudInternal.TutorialHubOverride()
			else
				open_menu(19)
			end
		else
			TBHud:toggleHub(true)
		end
	end)
end

---@class HudDynamicButtonData
---@field title string
---@field icon AtlasData
---@field action function
---@field displayCondition function

---Reloads Hub's dynamic buttons section. \
---**This must be executed after QueueList has received the list update.**
---@param override boolean?
function TBHud:reloadHubDynamicButtons(override)
	if (self.HubDynamicButtonsHolder == nil) then return end

	local playerInfoRaw = QueueList:getCurrentPlayerInfo()
	---@type QueueListPlayerInfo?
	local playerInfo = playerInfoRaw and {
		spectator = playerInfoRaw.spectator,
		admin = playerInfoRaw.admin,
		halfop = playerInfoRaw.halfop,
		op = playerInfoRaw.op
	}

	---First check if we actually need to reload any buttons
	---We don't want to run this code unless we actually know we'll have to reload buttons
	if (self.HubDynamicState ~= nil and not override) then
		if (self.HubDynamicState.game_type == self.WorldState.game_type and
			self.HubDynamicState.replay_mode == self.WorldState.replay_mode and
			table.equals(self.HubDynamicState.PlayerInfo or {}, playerInfo or {})) then
			return
		end
	end
	self.HubDynamicState = table.clone(self.WorldState)
	self.HubDynamicState.PlayerInfo = playerInfo
	self.HubDynamicButtonsHolder:kill(true)

	---@type HudDynamicButtonData[]
	local buttonOptions = {
		{
			title = TB_MENU_LOCALIZED.MOBILEHUDHUBSPECTATE,
			icon = {
				filename = "../textures/menu/general/spectate_joinqueue_icon.tga",
				atlas = { x = 0, y = 0, w = 128, h = 128 }
			},
			action = function() runCmd("spec", true) end,
			displayCondition = function()
				return playerInfo ~= nil and not playerInfo.spectator or false
			end
		},
		{
			title = TB_MENU_LOCALIZED.MOBILEHUDHUBJOINQUEUE,
			icon = {
				filename = "../textures/menu/general/spectate_joinqueue_icon.tga",
				atlas = { x = 128, y = 0, w = 128, h = 128 }
			},
			action = function() runCmd("enter", true) end,
			displayCondition = function()
				return playerInfo ~= nil and playerInfo.spectator or false
			end
		},
		{
			title = TB_MENU_LOCALIZED.REPLAYSSAVEREPLAY,
			icon = {
				filename = "../textures/menu/general/buttons/savewhite.tga"
			},
			action = function() dofile("system/replay_save.lua") end,
			displayCondition = function() return true end
		},
		{
			title = TB_MENU_LOCALIZED.MOBILEHUDSAVEMOD,
			icon = {
				filename = "../textures/menu/general/buttons/download.tga"
			},
			action = function()
				local modname = get_gamerule("mod")
				modname = utf8.gsub(modname, ".*[\\/]", "")
				if (export_mod("data/mod/downloads/" .. modname)) then
					TBMenu:showStatusMessage(modname .. " " .. TB_MENU_LOCALIZED.MOBILEHUDSAVEMODSUCCESS)
				else
					TBMenu:showStatusMessage(TB_MENU_LOCALIZED.MOBILEHUDSAVEMODFAILURE .. " " .. modname)
				end
			end,
			displayCondition = function()
				if (self.WorldState.game_type == 1) then return false end
				local firstSymbol = utf8.sub(get_gamerule("mod"), 0, 1)
				return firstSymbol == '/' or firstSymbol == "\\"
			end
		}
	}

	local featuredMoves = MoveMemory:getSuggestedMoves()
	---Insert two featured moves max at first positions in the list
	for i = 1, math.min(#featuredMoves, 2) do
		table.insert(buttonOptions, i, {
			title = featuredMoves[i].name,
			icon = {
				filename = "../textures/menu/general/movememory_icon.tga"
			},
			action = function() MoveMemory:playMove(featuredMoves[i], true) end,
			displayCondition = players_accept_input
		})
	end

	local buttonSize = math.min(50, math.floor(self.HubDynamicButtonsHolder.size.h / 5))
	local buttonsDisplayed = 0
	for _, v in pairs(buttonOptions) do
		if (v.displayCondition()) then
			local buttonHolder = self.HubDynamicButtonsHolder:addChild({
				pos = { 0, buttonsDisplayed * buttonSize },
				size = { self.HubDynamicButtonsHolder.size.w, buttonSize }
			})
			buttonsDisplayed = buttonsDisplayed + 1

			local button = buttonHolder:addChild({
				shift = { 0, 3 },
				interactive = true,
				bgColor = TB_MENU_DEFAULT_BG_COLOR,
				hoverColor = TB_MENU_DEFAULT_DARKER_COLOR,
				pressedColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
				shapeType = ROUNDED,
				rounded = 5
			})
			local buttonIcon = button:addChild({
				pos = { 10, 10 },
				size = { button.size.h - 20, button.size.h - 20 },
				bgImage = v.icon.filename,
				imageAtlas = v.icon.atlas ~= nil,
				atlas = v.icon.atlas
			})
			local buttonText = button:addChild({
				pos = { button.size.h, 5 },
				size = { button.size.w - button.size.h - 5, button.size.h - 10 }
			})
			buttonText:addAdaptedText(true, v.title, nil, nil, FONTS.MEDIUM, LEFTMID)
			button:addMouseUpHandler(function()
					self:toggleHub(false)
					v.action()
				end)
		end
	end

	if (not self.HubDynamicButtonsHolder:isDisplayed()) then
		self.HubDynamicButtonsHolder:show()
		self.HubDynamicButtonsHolder:hide()
	else
		self.HubHolder:reload()
	end
end

---Spawns right side hud hub menu
function TBHud:spawnHub()
	if (self.MainElement == nil) then return end

	if (self.HubHolder ~= nil) then
		self.HubHolder:kill()
	end
	self.HubHolder = self.MainElement:addChild({
		globalid = self.HubGlobalid,
		pos = { self.MainElement.size.w, 0 },
		size = { self.MainElement.size.w, self.MainElement.size.h },
		bgColor = UICOLORBLACK,
		interactive = true
	})
	self.HubHolder:addMouseUpHandler(function() self:toggleHub(false) end)

	local hubBackground = self.HubHolder:addChild({
		pos = { -self.HubSize.w - SAFE_X, 0 },
		size = { self.HubSize.w + SAFE_X, self.HubSize.h },
		bgColor = { 1, 1, 1, 0.7 },
		interactive = true
	})
	local hubMainHolder = hubBackground:addChild({
		pos = { 0, 0 },
		size = { self.HubSize.w, self.HubSize.h }
	})
	local topRowButtons = {
		{
			title = TB_MENU_LOCALIZED.MOVEMEMORYTITLE,
			image = "../textures/menu/general/movememory_icon.tga",
			action = function() if (MoveMemory.MainElement == nil) then MoveMemory:showMain() else MoveMemory.Quit() end end
		},
		{
			title = TB_MENU_LOCALIZED.MAINMENUMODLISTNAME,
			image = "../textures/menu/general/mods_icon.tga",
			action = function() dofile("system/mods.lua") end
		},
		{
			title = TB_MENU_LOCALIZED.MAINMENUGAMERULESNAME,
			image = "../textures/menu/general/gamerules_icon.tga",
			action = function() dofile("system/gamerules.lua") end
		},
		{
			title = TB_MENU_LOCALIZED.SHADERSATMOSNAME,
			image = "../textures/menu/general/shaders_icon.tga",
			action = function() dofile("system/atmo.lua") end
		}
	}
	local numButtons = #topRowButtons
	local buttonSize = (hubMainHolder.size.w - 20) / numButtons - 10 * ((numButtons - 1) / numButtons)
	local topButtonsHolder = hubMainHolder:addChild({
		pos = { 10, math.max(SAFE_Y, 20) },
		size = { hubMainHolder.size.w - 20, buttonSize }
	})
	for i, v in pairs(topRowButtons) do
		local buttonElement = topButtonsHolder:addChild({
			pos = { (i - 1) * (buttonSize + 10), 0 },
			size = { buttonSize, buttonSize },
			bgImage = "../textures/menu/button_backdrop.tga",
			imageColor = TB_MENU_DEFAULT_BG_COLOR,
			imageHoverColor = TB_MENU_DEFAULT_DARKER_ORANGE,
			imagePressedColor = TB_MENU_DEFAULT_DARKER_ORANGE,
			interactive = true
		})
		buttonElement:addMouseUpHandler(function()
			self:toggleHub(false)
			v.action()
		end)
		---Button icon, display it slightly above center so that it gets overlayed by text a bit less
		buttonElement:addChild({
			pos = { 10, 2 },
			size = { buttonElement.size.w - 20, buttonElement.size.h - 20 },
			bgImage = v.image
		})
		local buttonTitleHolder = buttonElement:addChild({
			pos = { 0, -30 },
			size = { buttonElement.size.w, 30 },
			bgColor = buttonElement.imageAnimateColor,
			shapeType = ROUNDED,
			rounded = { 0, 5 }
		})
		buttonTitleHolder:addChild({ shift = { 5, 2 }}):addAdaptedText(false, v.title)
	end

	local mainMenuButton = hubMainHolder:addChild({
		pos = { 10, -50 - math.max(SAFE_Y, 20) },
		size = { hubMainHolder.size.w - 20, 50 },
		interactive = true,
		bgColor = TB_MENU_DEFAULT_BG_COLOR,
		hoverColor = TB_MENU_DEFAULT_DARKER_COLOR,
		pressedColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
		shapeType = ROUNDED,
		rounded = 5
	})
	mainMenuButton:addChild({ shift = { 10, 5 }}):addAdaptedText("> " .. TB_MENU_LOCALIZED.MOBILEHUDTOMAINMENU)
	mainMenuButton:addMouseUpHandler(function() open_menu(19) self:toggleHub(false) end)

	local middleSectionHolder = hubMainHolder:addChild({
		pos = { topButtonsHolder.shift.x, topButtonsHolder.shift.y + topButtonsHolder.size.h + 20 },
		size = { topButtonsHolder.size.w, hubMainHolder.size.h - (topButtonsHolder.shift.y + topButtonsHolder.size.h + 20) - (mainMenuButton.size.h + 20 + math.max(SAFE_Y, 20)) }
	})
	self.HubDynamicButtonsHolder = middleSectionHolder
	self:reloadHubDynamicButtons()

	self.HubHolder:hide(true)
end

---Toggles right hub menu on or off
---@param state boolean
function TBHud:toggleHub(state)
	if (state == true) then
		self:reloadHubDynamicButtons(true)
		self.HubHolder:show(true)
	end

	local clock = UIElement.clock
	if (state == true) then
		self.HubHolder:moveTo(self.HubSize.w)
	end
	self.HubHolder:addCustomDisplay(true, function()
		local tweenValue = (UIElement.clock - clock) * 6
		if (state) then
			self.HubHolder:moveTo(UITween.SineFrameTween(self.HubHolder.pos.x, 0, tweenValue))
		else
			self.HubHolder:moveTo(UITween.SineFrameTween(self.HubHolder.pos.x, self.HubSize.w + SAFE_X, tweenValue))
		end

		if (tweenValue >= 1) then
			if (state) then
				self.HubHolder:addCustomDisplay(true, function() end)
			else
				self.HubHolder:hide(true)
			end
		end
	end)
end

---Spawns the chat button for touch UI
function TBHud:spawnChatButton()
	if (self.MainElement == nil) then return end

	local chatButtonHolder = self.MainElement:addChild({
		pos = { self.DefaultSmallerButtonSize * 0.4, -self.DefaultSmallerButtonSize * 1.5 },
		size = { self.DefaultSmallerButtonSize, self.DefaultSmallerButtonSize }
	})
	self.ChatButtonHolder = chatButtonHolder
	local chatButton = TBHudInternal.generateTouchButton(chatButtonHolder, "../textures/menu/general/buttons/chat.tga")
	self.ChatButtonHolderBadge = chatButton:addChild({
		pos = { chatButton.size.w * 0.66, -chatButton.size.h - chatButton.size.h * 0.125 },
		size = { chatButton.size.w * 0.5, chatButton.size.h / 3 },
		bgColor = TB_MENU_DEFAULT_BG_COLOR,
		shapeType = ROUNDED,
		rounded = chatButton.size.h / 4
	})
	self.ChatButtonHolderBadge:hide(true)

	chatButtonHolder:addCustomDisplay(function()
		if (self.ChatHolder ~= nil) then
			if (chatButton:isActive() and self.ChatHolder:isDisplayed()) then
				chatButton:setActive(false)
			elseif (not chatButton:isActive() and not self.ChatHolder:isDisplayed()) then
				chatButton:setActive(true)
				self:setChatNotification()
			end
		end
	end)
	chatButton:addMouseUpHandler(function()
		self:toggleChat(true)
	end)
end

---Initialized popup manager UIElement
function TBHudInternal.PopupInit()
	if (TBHudPopup.Manager) then
		if (not TBHudPopup.Manager:isDisplayed()) then
			TBHudPopup.Manager:show()
		end
		return
	end

	TBHudPopup.Manager = UIElement:new({
		globalid = TBHud.Globalid,
		pos = { 0, 0 },
		size = { 0, 0 }
	})
	TBHudPopup.Manager:addCustomDisplay(true, function()
			if (not TBHudPopup.PopupActive and #TBHudPopup.Queue > 0) then
				TBHudPopup.PopupActive = true
				TBHudPopup.Queue[1].__launchClock = UIElement.clock
				TBHudPopup.Queue[1]:show()
				table.remove(TBHudPopup.Queue, 1)
				for _, v in pairs(TBHudPopup.Queue) do
					if (v:isDisplayed()) then
						v:hide()
					end
				end
			end
			if (#TBHudPopup.Queue == 0) then
				TBHudPopup.Manager:hide()
			end
		end)
	TBHudPopup.Manager:show()
end

---Updates popup's launch time to trigger close animation
function TBHudPopup:Close()
	self.__launchClock = UIElement.clock - self.__duration - 0.2
end

---Creates a generic mobile popup view at the top of the screen
---@param duration ?number
---@return TBHudPopup
function TBHudPopup.New(duration)
	TBHudInternal.PopupInit()

	local safe_y = math.max(10, SAFE_Y)
	local popupWidth = math.min(1000, WIN_W * 0.6)
	local popupHeight = math.min(100, WIN_H * 0.2)

	---@type TBHudPopup
	---@diagnostic disable-next-line: assign-type-mismatch
	local popupView = UIElement:new({
		globalid = TBHud.Globalid,
		pos = { (WIN_W - popupWidth) / 2, -popupHeight },
		size = { popupWidth, popupHeight },
		interactive = true,
		bgColor = table.clone(TB_MENU_DEFAULT_BG_COLOR),
		shapeType = ROUNDED,
		rounded = 10
	})
	setmetatable(popupView, TBHudPopup)
	popupView.bgColor[4] = 0.9
	popupView.__duration = duration or TBHudPopup.DefaultDuration
	popupView.__touchPos = { x = -1, y = -1 }
	popupView.__touchDelta = { x = 0, y = 0 }
	popupView.killAction = function() TBHudPopup.PopupActive = false end

	local mouseUp = function()
		enable_mouse_camera_movement()
		popupView.__touchPos.x = -1
		popupView.__touchPos.y = -1
		popupView.__touchDelta.x = 0
		popupView.__touchDelta.y = 0
		popupView.__launchClock = popupView.__launchClock + (UIElement.clock - popupView.__touchClock)
		popupView.__touchClock = UIElement.clock
	end
	popupView:addMouseHandlers(function(_, x, y)
			disable_mouse_camera_movement()
			popupView.__touchPos.x = x
			popupView.__touchPos.y = y
			popupView.__touchClock = UIElement.clock
		end, mouseUp, function(x, y)
			if (popupView.hoverState == BTN_DN) then
				popupView.__touchDelta.x = x - popupView.__touchPos.x
				popupView.__touchDelta.y = y - popupView.__touchPos.y
			end
		end, nil, mouseUp)

	---Eases popup towards `targetY` for the current frame and moves it to the rounded result. \
	---Unrounded position is kept between frames so rounding can't speed up or stall the animation at high frame rates.
	---@param targetY number
	---@param ratio number
	---@param round function
	local tweenPopupY = function(targetY, ratio, round)
		if (popupView.__tweenY == nil or round(popupView.__tweenY) ~= popupView.pos.y) then
			popupView.__tweenY = popupView.pos.y
		end
		popupView.__tweenY = UITween.SineFrameTween(popupView.__tweenY, targetY, ratio)
		popupView:moveTo(nil, round(popupView.__tweenY))
	end

	popupView:addCustomDisplay(function()
			if (popupView.__launchClock == nil) then return end
			if (popupView.pos.y < safe_y) then
				tweenPopupY(safe_y, UIElement.clock - popupView.__launchClock, math.ceil)
				popupView:updatePos()
			else
				popupView:addCustomDisplay(function()
					if (UIElement.clock - popupView.__launchClock > popupView.__duration) then
						if (popupView.pos.y > -popupView.size.h) then
							tweenPopupY(-popupView.size.h, UIElement.clock - popupView.__duration - popupView.__launchClock, math.floor)
							popupView:updatePos()
						else
							popupView:kill()
						end
					elseif (popupView.__touchPos.y ~= -1) then
						if (popupView.__touchDelta.y ~= 0) then
							popupView.__touchPos.x = MOUSE_X
							popupView.__touchPos.y = MOUSE_Y
							popupView:moveTo(nil, popupView.__touchDelta.y, true)
							if (popupView.pos.y > safe_y) then
								popupView:moveTo(nil, safe_y)
							end
							popupView:updatePos()
							if (math.abs(popupView.__touchDelta.y) > 25 or popupView.pos.y < -popupView.size.h * 0.8) then
								popupView:Close()
							end
							popupView.__touchDelta.y = 0
							popupView.__touchDelta.x = 0
						end
					elseif (popupView.pos.y ~= safe_y and popupView.__touchClock ~= nil) then
						tweenPopupY(safe_y, (UIElement.clock - popupView.__touchClock) * 2, math.ceil)
					end
				end, true)
			end
		end, true)

	table.insert(TBHudPopup.Queue, popupView)
	return popupView
end

require("system.chat_touch")

TBHud.Reload()
add_hook("resolution_changed", TBHud.HookNameUI, TBHud.Reload)
add_hook("new_game", TBHud.HookNameUI, TBHudInternal.refreshButtons)
add_hook("spec_update", TBHud.HookNameUI, TBHudInternal.refreshButtons)
add_hook("bout_update", TBHud.HookNameUI, TBHudInternal.refreshButtons)
add_hook("enter_frame", TBHud.HookNameUI, TBHudInternal.refreshButtons)
add_hook("enter_freeze", TBHud.HookNameUI, TBHudInternal.refreshButtons)
add_hook("exit_freeze", TBHud.HookNameUI, TBHudInternal.refreshButtons)
add_hook("new_game_mp", TBHud.HookNameUI, TBHudInternal.refreshButtons)
