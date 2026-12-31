# Agent Guide: Writing Toribash UI Scripts

Concise, task-oriented guide for LLM/agent-authored Toribash UI scripts.
For the full low-level reference see [UIELEMENT.md](UIELEMENT.md) and
[NATIVE_API.md](NATIVE_API.md); for the shipped docs map see
[INDEX.md](INDEX.md).

## Read this first

- **Where scripts go:** `data/script/<name>.lua` (relative to the game
  directory). Shipped scripts in `data/script/toriui/` and
  `data/script/system/` are readable reference implementations.
- **Loading:** the Scripts menu, the in-game console command
  `/ls <name>.lua`, or — in dev/test builds — the `--script <name>.lua`
  flag (see `tests/lua/README.md`). Reloading with `/ls <name>.lua`
  unloads the previous copy of a script first.
- **Language:** LuaJIT 2.1 in Lua 5.1 compatibility mode. Write Lua 5.1
  syntax: no `goto`, integer division or Lua 5.3 bitwise operators in
  shipped scripts. Use the `bit` library for bit operations. Varargs use
  `...`; the old implicit `arg` table is not available. String escapes
  follow Lua 5.1: unknown escapes keep the character (so `"\;"` is `";"`
  and `"\x41"` is `"x41"`); `\x`, `\u{}` and `\z` are not escapes.
  `math.random` uses LuaJIT's PRNG, so seeded sequences differ from PUC
  Lua 5.1; its argument handling still matches Lua 5.1.
- **Runtime differences:** `#t` and `unpack(t)` stop at the first nil
  gap, so `{1, nil, 3}` has length 1 (Lua 5.1 reported 3); pass explicit
  bounds to `unpack` when a table may have holes. Tail calls are
  disabled, so a very long `return f()` chain can overflow the stack
  (about 100,000 deep fails); use a loop instead.
- **Launch arguments:** text after the filename in `/ls <name>.lua args`
  is available as the global string `ARG` (the legacy `parse_file` path
  sets `ARG1` instead). Treat both as possibly `nil`/empty:
  `local arg = ARG or ARG1 or ""`. A common pattern is
  `/ls myscript.lua exit` to destroy a previously created UI.
- **Sandbox restrictions** (enforced at Lua startup):
  - `os.execute`, `io.popen`, `os.exit`, `os.getenv`, `os.remove`,
    `os.rename`, `os.setlocale` and `package.loadlib` are removed;
    `package.cpath` is emptied, so no C modules can be loaded. The
    `debug`, `ffi` and JIT control/introspection libraries (`jit`,
    `jit.util`, `jit.opt`, `jit.profile`) are not exposed.
  - All script loaders (`load`, `loadstring`, `loadfile`, `dofile`,
    `require` and startup/engine loading) accept source only; precompiled
    bytecode is refused.
  - `io.open(filename, mode, datadir)` resolves relative to
    `data/script/` by default; pass a truthy third argument to resolve
    relative to the game directory. Paths containing `../`, the login
    data file, and `startup.lua` are rejected.
  - `require("toriui.ui")` resolves under `data/script/` (and
    `data/script/modules/`). `dofile`/`loadfile` behave like `io.open`.
  - Prefer the `Files` class (`system/iofiles.lua`) for cross-platform
    file I/O instead of raw `io.open`.

## Lifecycle & cleanup

- Hooks: `add_hook(event, set_name, func)`, `remove_hook(event, set_name)`,
  `remove_hooks(set_name)`. There is only one function per
  `(event, set_name)` pair — re-adding replaces it. Hook order is
  deterministic, and a hook returning a non-zero value stops later hooks
  for that event. The `"unload"` event fires when a new script is loaded.
- **Always clean up on unload:** remove your hooks and kill your root
  elements. Leaked elements keep rendering and intercepting input.
- Prefer the `toriui/ui.lua` facade (below): a scope gets a unique
  `globalid`, registers its own `unload`/draw handling, and
  `scope:cleanup()` (or script unload) destroys everything it created.
  Allocate ids with `UI.allocateGlobalId()` — do not reuse ids used by
  the main menu (`TB_MENU_HUB_GLOBALID`) or other scripts.
- Rendering: elements in the default menu context are drawn by the main
  menu. Elements with a custom `globalid` are only drawn if something
  calls `UIElement.drawVisuals(globalid)` from a `draw2d` hook — the
  facade's auto-draw does this for you (disable with
  `UI.scope(name, { autoDraw = false })`).

## Recommended: the `toriui/ui.lua` facade

Use this for new scripts. Minimal complete example:

```lua
local UI = require("toriui.ui")
local ui = UI.scope("my_panel") -- unique globalid; auto draw + cleanup on unload

local panel = ui:panel({ id = "my_panel_root", x = 100, y = 100, width = 300, height = 200 })
ui:label({ parent = panel, id = "title", text = "My Panel", x = 16, y = 12, width = 268, height = 28, font = FONTS.MEDIUM })
ui:button({ parent = panel, id = "close_btn", text = "Close", x = 16, y = 144, width = 268, height = 36,
    onClick = function() ui:cleanup() end })
```

Conventions:

- `parent` — parent element; omit for a root element. `x`/`y` are
  relative to the parent (absolute for roots); `width`/`height` (alias
  `w`/`h`) are the size. Named forms (`x=`, `w=`) are translated to the
  low-level `pos`/`size` tables for you.
- `id` — stable, unique-per-scope string id. **Always set ids** on
  elements you (or tests/tools) need to find later.
- Common options on every widget: `parent`, `x`/`y` (or `pos = {x, y}`),
  `width`/`height` (or `w`/`h`, or `size = {w, h}`), `id`, `role`,
  `label`, `meta` (all passed through to `UIElement.new` for
  introspection, see below), plus low-level appearance options such as
  `bgColor`, `hoverColor`, `pressedColor`, `shapeType`, `rounded`.
  Anything not listed for a specific widget is passed through to
  `UIElement.new` (see UIELEMENT.md). Scope-created elements get
  `alwaysReceiveInput = true` by default; opt out per element with
  `alwaysReceiveInput = false` (or `receiveInputOverMenu = false`).
- Scope options: `UI.scope(name, { globalid = ..., autoDraw = false,
  autoCleanup = false, receiveInputOverMenu = false })` (`autoCleanup`
  alias `cleanupOnUnload`). A scope owns a unique `globalid`
  (`scope.globalid`), draws itself from a `draw2d` hook, and
  `scope:cleanup()` (alias `scope:destroy()`) kills all its elements
  and removes its hooks. `scope:addHook(event, fn, name?)` (alias
  `scope:hook`) registers a hook that `cleanup()` removes.

Widget reference (specific options and element methods; facade widgets
also support `:getValue()`/`:setValue(v, fire?)` and
`:getText()`/`:setText(text)` unless noted):

| Widget | Specific options | Element methods |
|---|---|---|
| `scope:panel(opts)`, `scope:create(opts)` / `scope:element(opts)` | container / raw `UIElement`; panel opts pass through | — |
| `scope:label(opts)` | `text` (alias `label`/`caption`), `font` (`FONTS.*`), `align`, `color` | `:setText(t)` |
| `scope:button(opts)` | `text`, `onClick(elem, btn, x, y)` (aliases `onDown`/`onHover`/`onRightClick`) | `:setText(t)`, `:getText()` |
| `scope:textInput(opts)` | `value`/`text`, `placeholder`, `onChange(v, elem)`, `onEnter(v, elem)` | `:getValue()`/`:setValue(v)`, `:getText()`/`:setText(t)`, `:focus()` (core) |
| `scope:toggle(opts)` / `scope:checkbox(opts)` | `value`/`checked` (boolean), `text`, `onChange(v, elem)` | `:getValue()`/`:setValue(v, fire?)` |
| `scope:slider(opts)` | `min`, `max`, `step`, `value`, `onChange(v, elem)` | `:getValue()`/`:setValue(v, fire?)`, `:increment()`, `:decrement()`, `:setRange(min, max)` |
| `scope:dropdown(opts)` / `scope:select(opts)` | `options` (strings or `{value, label, id, disabled}`), `value`, `placeholder`, `onChange(v, elem)` | `:getValue()`/`:setValue(v, fire?)`, `:openList()`/`:closeList()`/`:isOpen()`/`:selectIndex(i, fire?)` |
| `scope:list(opts)` / `scope:scrollList(opts)` / `scope:listView(opts)` | `items`, `rowHeight`, `padding`, `onSelect(value, index, elem)`, `onChange(value, elem)`; vertical wheel scrolling | `:getValue()`/`:setValue(...)`, `:scrollBy(n)`, `:setScroll(n)`, `:scrollToItem(i)`, `:getScroll()`, `:getMaxScroll()`, `:selectIndex(i, fire?)` |
| `scope:modal(opts)` | `title`, `message`, `open`, `closeOnBackdrop`, `onClose` | `:open()`/`:close()`/`:isOpen()`/`:cleanup()`; backdrop at `modal.backdrop` |
| `scope:confirm(opts)` | `title`, `message`, `confirmText`, `cancelText`, `onConfirm`, `onCancel`; button ids `id.."__confirm"` / `id.."__cancel"` (or `confirmId`/`cancelId`) | like `modal` |
| `scope:tooltip(opts)` | `text`, `target` (element or id) | `:showTooltip()`/`:hideTooltip()`/`:setText()`; auto-shows while an interactive target is hovered/focused |
| `scope:window(opts)` | `title`, `draggable` (default true), `headerHeight`, `showClose`, `closeText`, `onMove(x, y, win)`, `onClose(win)` | drag by the title bar; `:open()` shows, `:close()` hides + fires `onClose`, `:isOpen()`, `:setTitle(t)`, `:cleanup()` kills just this window |

Lifecycle distinction that matters: `win:close()` / `modal:close()`
only *hide* (and fire `onClose`); they do not destroy anything.
`scope:cleanup()` destroys every element and hook of the scope, and
script unload does it automatically (unless `autoCleanup = false`).

- Layout helpers: `scope:center(elem)`,
  `scope:layoutColumn(elems, opts)`, `scope:layoutRow(elems, opts)`,
  `scope:layoutStack(elems, opts)` (overlap), `scope:layoutWrap(elems,
  opts)` (flow rows), `scope:layoutGrid(elems, opts)` (`columns`/`cols`,
  `cellW`/`cellH` or `w`/`h` area, `gap`, `padding`, `align`, `valign`,
  `stretch`), `scope:autoSize(elem, opts)` (fit to children + padding),
  `scope:anchor(elem, spec)` (`left`/`right`/`top`/`bottom`/`centerX`/
  `centerY`/`width`/`height`/`x`/`y`, re-applied on `resolution_changed`),
  and `scope:safeArea()` (returns `{x, y, w, h}`). The same helpers
  exist as `UI.*` functions (`UI.anchorElement`, etc.) for low-level use.
- Copy-ready examples live in `data/script/toriui/examples/`:
  `basic_panel.lua`, `window_list.lua`, `confirm_dialog.lua`, and
  `color_palette.lua` (a `/palette` chat-command panel, see below).
- Input over the new menu: the engine normally lets only main-menu
  elements (`globalid == TB_MENU_MAIN_GLOBALID`) receive pointer input
  while `TB_MENU_MAIN_ISOPEN == 1`. Scope-created elements set
  `alwaysReceiveInput = true` by default so panels stay clickable with
  the menu open; opt out with
  `UI.scope("name", { receiveInputOverMenu = false })` or per element
  with `alwaysReceiveInput = false`. Low-level UI can set
  `UIElement.new({ ..., alwaysReceiveInput = true })` or toggle it with
  `elem:setAlwaysReceiveInput(bool)`.

## Low-level UIElement (full control)

All existing `UIElement` APIs remain supported. Use this when you need
behaviour the facade does not cover:

```lua
local GLOBALID = UI.allocateGlobalId()
local root = UIElement.new({
    globalid = GLOBALID, id = "my_panel_root", role = "panel",
    pos = {100, 100}, size = {300, 200}, bgColor = {0, 0, 0, 0.8},
    shapeType = ROUNDED, rounded = 8,
})
local btn = root:addChild({
    pos = {16, 144}, size = {268, 36}, interactive = true, id = "close_btn",
})
btn:addAdaptedText("Close")

local function cleanup()
    remove_hooks("my_panel")
    if root and not root.destroyed then root:kill() end
end
btn:addMouseUpHandler(cleanup)

add_hook("draw2d", "my_panel", function() UIElement.drawVisuals(GLOBALID) end)
add_hook("unload", "my_panel", cleanup)
```

Notes: `pos`/`size`/`shift` accept array (`{x, y}`) or named
(`{x = 1, y = 2}` / `{w = 1, h = 2}`) forms; negative positions are
relative to the parent's right/bottom edge; unknown options are
rejected when the strict flag is on (next section). For text fields,
sliders, dropdowns and toggles, prefer the facade or the existing helpers
`TBMenu:spawnTextField2()`, `TBMenu:spawnSlider2()`,
`TBMenu:spawnDropdown()`, `TBMenu:spawnToggle2()` (see
[MENU_MANAGER.md](MENU_MANAGER.md)) unless the facade covers your case.
Low-level interactive elements can set `alwaysReceiveInput = true` (or
call `elem:setAlwaysReceiveInput(true)`) to keep receiving pointer input
while the new main menu is open; scope-created elements enable it by
default.

## Finding & controlling UI

Give elements an `id` (optionally `role`/`label`/`meta`) and address
them by id instead of holding fragile references:

- `UIElement.find(id, globalid?)` — first element with that id.
- `UIElement.getAll(globalid?)`, `UIElement.findByText(text, opts)`.
- `UIElement.getTree(globalid?, opts)` / `UIElement.dumpTree(globalid?, opts)`
  — inspect the whole element tree (ids, bounds, state). Start here when
  debugging "my button doesn't work".
- Per element — these are **static functions on `UIElement`**; pass the
  element *or its id string* as the first argument:
  - `UIElement.getBounds(target)` → `{x, y, w, h, left, top, right, bottom, cx, cy}` or `nil`
  - `UIElement.getState(target, opts?)` → plain snapshot table (`id`, `role`, `label`, `text`, `value`,
    `displayed`, `bounds`, `parent*`, `childCount`, `callbacks`, …; `opts` may set `includeMeta`/`includeBounds`/`includeCallbacks`) or `nil`
  - `UIElement.getText(target)` / `UIElement.setText(target, text)` → text, or element/`false`
  - `UIElement.getValue(target)` / `UIElement.setValue(target, value)` → value, or element/`false`
  - `UIElement.getChildren(target)` → child array or `nil`

  Example: `UIElement.getBounds("close_btn")`,
  `UIElement.setText("title_label", "Hello")`. Because elements use
  `UIElement` as their metatable, `elem:getBounds()` etc. also work on a
  live element instance — but only the static form can take an id
  string. Facade widgets additionally attach their own per-element
  `:getText()`/`:setText()`/`:getValue()`/`:setValue()` (see the widget
  table above); prefer the static forms when you only have an id.
- Synthetic actions (for tests/automation):
  `:click()`, `:rightClick()`, `:hover()`, `:focus()`, `:typeText(s)`.
  Like the introspection helpers these are `UIElement` functions taking
  an element or id (`UIElement.click("close_btn")` works too).
- Low-level injectors when you must simulate raw input:
  `UIElement.injectMouseMove/injectMouseDown/injectMouseUp/injectClick`,
  `UIElement.injectKeyDown/injectKeyUp/injectText`.

Synthetic clicks return `false` for hidden, destroyed or inactive
elements — check the return value instead of assuming the handler ran.

## Chat commands (`/command` hook)

A slash command typed in chat that the engine does **not** handle is
offered to Lua scripts before it is sent on or reported as unknown.
The flow (in-game console input, `handle_console_input` in
`src/tb_console.cpp`):

1. The line starts with `/` and has at least one more character.
2. The engine first tries `parse_api_cmd(text after "/")` (`src/api_wrapper.cpp`).
   If it handles the command it returns `0` and processing stops —
   Lua never sees it. Built-in commands (`/help`, `/ls`, `/opt`, …)
   are case-insensitive and can shadow a name you wanted for yourself,
   so pick an unused command name. (Multiplayer-only built-ins return
   `2` when offline; they still reach step 3 before the
   "only available during multiplayer" message.)
3. Otherwise your Lua `"command"` hooks run
   (`TBLuaWrapper::command_callback` in `src/lua_wrapper.cpp`). The
   callback receives **one string argument**: everything after the
   leading `/`, exactly as typed, including arguments —
   e.g. `/preview mary` passes `"preview mary"`. Parse the first token
   yourself; the engine case-folds built-in names but Lua receives the
   name as typed, so compare case-insensitively.
4. Return semantics: hook dispatch stops at the first non-zero return
   value. If the result is non-zero, the command is **consumed**: it is
   not sent to the server and no "Unknown command" message appears.
   Return `0`/`nil` to leave it unhandled (in multiplayer it is then
   sent to the server with the name case-matched; offline you get
   "Unknown command. Use /help for help."). A Lua error in the callback
   also leaves the command unhandled.
5. Exception: in the matchmake chat tab, slash lines go straight to the
   matchmake server and never reach Lua.

Register with a unique set name (one function per `(event, set_name)`),
and clean up on unload — directly with `remove_hook`, or through a
facade scope whose hooks `scope:cleanup()` removes:

```lua
local SET_NAME = "my_preview"
local panel = nil -- built lazily on first use, toggled afterwards

local function onCommand(command)
    local name = tostring(command or ""):match("^(%S+)")
    if (name == nil or name:lower() ~= "preview") then
        return 0 -- not ours: fall through to server / "Unknown command"
    end
    if (panel == nil or panel.destroyed) then
        panel = buildPanel() -- your scope window (scope:panel has no :isOpen())
    end
    if (panel:isOpen()) then panel:close() else panel:open() end
    return 1 -- consume
end

add_hook("command", SET_NAME, onCommand)
add_hook("unload", SET_NAME, function()
    remove_hook("command", SET_NAME)
    if (panel and not panel.destroyed) then panel:kill() end
    panel = nil
end)
```

With the facade, `ui:addHook("command", onCommand, SET_NAME)` registers
the same hook and script unload / `ui:cleanup()` removes it for you.
`data/script/toriui/examples/color_palette.lua` is a complete worked
example (its `/palette` command toggles a window).

## Player colors & color catalog

The catalog is the global `COLORS` table, generated by the engine from
its color enum (`export_color_names`): one field per color name,
uppercased (`COLORS.RED`, `COLORS.DARK_RED`, …), plus
`COLORS.NUM_COLORS`. **Valid color ids are the integers
`0 .. COLORS.NUM_COLORS - 1`** — never hardcode the count (it grows
when colors are added; the EmmyLua stub in `system/system_defines.lua`
can lag behind, so trust the runtime table). Lookup helpers (both
raise a Lua error for an out-of-range id — validate first or `pcall`
them, as `system/tooltip_manager.lua` does):

- `get_color_info(id)` → `{ name, game_name, r, g, b }`: `name` is the
  internal name (`"dark_red"`), `game_name` is the store-facing name
  (or `name` when the color has none), `r`/`g`/`b` are floats that can
  exceed `1.0` for glow colors — clamp before using them as UI colors.
- `get_color_rgba(id)` → `{ r, g, b, 1 }` array (same values, alpha 1).

Id `0` (`COLORS.NONE`, name `"none"`) means *no color / the default
look*: its stored rgb is white, but many systems treat `0` specially
(e.g. color lookups fall back to an alternate color when the id is `0`
— see `get_color_default`; chat color options where `0` keeps the
chat's own colors; and tooltips that label it "Default"). Setting a
slot to `0` normally restores that slot's default appearance; don't
render a swatch for it as if it were white.

Not every catalog id is a wearable tori color:

- Ids `77..94` (`COLORS.TEXT` … `COLORS.MSG_URLSEL`) are the legacy
  UI/text/chat color block (see the comments in `src/struct_color_t.h`:
  no longer used for the GUI, repurposed as item colors). Wearable-color
  pickers generally don't offer them; a palette should skip this range.
- Ids `21..25` (`RELAX`, `RELAX_SEL`, `HOLD`, `HOLD_SEL`, `FRACTURE`)
  are also used as joint-indicator colors: `RELAX`/`HOLD` are the
  fallback colors drawn for a joint colored `0`, and `FRACTURE` colors
  the fracture indicator.

The engine's setters accept any id in range, so "no error" does not
mean "sensible for this slot". For a wearable palette offer
`1 .. NUM_COLORS-1` excluding `77..94` (the example does exactly this).

Reading what a player currently wears — `get_player_colors(player)`
returns a **0-based** table (note `#t` is useless on it — iterate with
`pairs` or explicit `0..n` loops and nil-check):

```
{
    blood=, ghost=, impact=, grip=, text=, timer=, emote=, bruise=,  -- color ids
    trails = { [0]=, [1]=, [2]=, [3]= },       -- left hand, right hand, left foot, right foot
    bodies = { [0]={ color=, primary=, secondary=, item?, grab_item? }, ... }, -- [0] = HEAD
    joints = { [0]={ force=, relax=, item? }, ... },  -- [0] = NECK; item is a 3D-item color id
    hairs  = { <colorid>, ... },               -- 1-based, only enabled hairs
}
-- bodies[i].primary/secondary are that bodypart's gradient colors.
```

`get_joint_colors(player, joint)` returns **two values, force first**:
`local force, relax = get_joint_colors(player, joint)`. Extra joints
(index ≥ 20 in a mod) map to the classic joint they hang from, in both
the getter and the setters.

Setting colors on player `p` (these validate player and color ids and
report/raise on bad input, so only call them for a player that exists).
Exception: `set_gradient_color` checks only the player — it does **not**
validate `primary`/`secondary` color ids and does not raise for an
out-of-range id (it reads past the color table), so callers must check
both ids against `COLORS.NUM_COLORS` before calling it.

- All classic joints: `set_joint_force_color(p, id)`,
  `set_joint_relax_color(p, id)`.
- One joint: `set_selected_joint_force_color(p, joint, id)` /
  `set_selected_joint_relax_color(p, joint, id)`, or
  `set_joint_color(p, relax, force [, joint])` — note **relax before
  force**, the opposite of `get_joint_colors`' return order.
- Gradients: `set_gradient_primary_color(p, id)` /
  `set_gradient_secondary_color(p, id)` set that gradient half for every
  bodypart **except** HEAD(0), BREAST(1), CHEST(2), R_PECS(5) and
  L_PECS(8), and reload the skin. `set_gradient_color(p, primary, secondary)`
  sets both in one pass, but beware its zero-pair caveat: it early-returns
  when bodypart 0 (HEAD) already holds the requested pair — HEAD is
  never updated by any of these setters and defaults to `(0, 0)`, so
  `set_gradient_color(p, 0, 0)` does **not** clear the other bodyparts.
  Use the two single setters to restore/clear gradients reliably.

Safe snapshot/restore: snapshot every joint separately and restore each
with `set_joint_color(player, relax, force, joint)`. Gradient restore is
necessarily global because the gradient setters apply to every
gradient-bearing bodypart and there is no per-bodypart gradient setter;
`bodies[3]` (STOMACH) is updated by them while `bodies[0]` (HEAD) is
skipped, so differing per-part gradients cannot be restored individually.

```lua
local function snapshotColors(player)
    local ok, colors = pcall(get_player_colors, player)
    if (not ok or type(colors) ~= "table") then return nil end
    local joints = {}
    for joint, values in pairs(colors.joints or {}) do
        if (type(joint) == "number" and type(values) == "table") then
            joints[joint] = {
                force = values.force or 0,
                relax = values.relax or 0,
            }
        end
    end
    local grad = (colors.bodies or {})[3] or {}
    return {
        joints = joints,
        gradPrimary = grad.primary or 0,
        gradSecondary = grad.secondary or 0,
    }
end

local function restoreColors(player, snap)
    if (snap == nil) then return end
    for joint, values in pairs(snap.joints or {}) do
        set_joint_color(player, values.relax, values.force, joint) -- relax first!
    end
    set_gradient_primary_color(player, snap.gradPrimary or 0)
    set_gradient_secondary_color(player, snap.gradSecondary or 0)
end
```

See `data/script/toriui/examples/color_palette.lua` for a complete
command-opened palette using these calls.

## Testing, errors & validation

- Tests and test-only helpers live in the repository under `tests/lua/`
  (headless Lua suite, in-game test runner, `uitest.lua`, automation
  bridge and `TB_TESTS` build instructions); see `tests/lua/README.md`.
  Test-only modules are not shipped with the game.
- Validation: `UIElement.new()` is tolerant by default like the original
  core (unknown/legacy options are ignored silently, and partial/named
  geometry or non-string/duplicate `id`s do not raise). Set
  `UIElement.debugOptions = true` while developing to log unknown/mistyped
  option warnings via `Files.LogError` (with a nearest-name suggestion,
  e.g. `bgcolor` → `bgColor`) and store the last one in
  `UIElement.lastWarning`; set `UIElement.strict = true` to turn those
  warnings (plus invalid `id`s and duplicate `id`s) into Lua errors.
  Missing `pos`/`size` still raise clear errors.
- Common failures: clicking a hidden/inactive element (returns
  `false`), typing into a text field that does not have focus
  (`:focus()` first), duplicate ids, reusing another script's
  `globalid`, and forgetting the `unload` cleanup.
- Script errors abort the failing call and are reported in-game;
  `Files.LogError(msg)` writes to the log (`stderr.txt`) without
  spamming chat. Note `print()` is an `echo()` wrapper, not stdout —
  avoid chat spam in shipped scripts.
- **`Files` is not a builtin global:** it only exists after some script
  runs `require("system.iofiles")` (which sets the global `Files`).
  `UIElement`'s option-warning logger handles this itself (it requires
  the module lazily), but your own code must either require it first —
  `local Files = require("system.iofiles")` or just
  `require("system.iofiles")` for the global — or skip it entirely.
  `Files.LogError` is only a timestamped wrapper around the native
  `perror(msg)` (registered by the engine, no require needed), which
  writes to the same error log; use `perror(msg)` when you don't want
  the dependency.

## Native API

Native C++ functions available to LuaJIT 2.1 scripts are listed in
[NATIVE_API.md](NATIVE_API.md) (generated from `src/lua_wrapper.cpp` /
`src/lua_util.cpp`; regenerate with `python3 src/gen_lua_api.py` or
`make lua-api-docs`). Test-only natives are conditional (`#ifdef TB_TESTS`)
and only exist in test builds; see `tests/lua/README.md`.
Frequently used ones: `set_color`, `draw_quad`, `draw_disk`,
`draw_text_angle_scale`, `get_string_length`, `generate_font`,
`load_texture`/`unload_texture`, `get_window_size` /
`get_window_safe_size`, `get_option`/`set_option`, `get_world_state`,
`get_game_rules`, `run_frames`, `screenshot` (on builds with
`WITH_PNG_SCREENSHOTS` — current macOS/Windows/Linux targets — default
`screenshot("name")` creates `screenshots/name.png` as PNG, appending
`.png` when needed; iOS and Android do not define it and fall back to a
BMP at the exact `screenshots/name` filename; optional `filetype = 1`
writes PPM to the exact filename. The name must stay inside
`screenshots/`: `..`, absolute paths (leading `/` or `\`), drive/colon
names such as `C:...` or `name:stream`, and `tb_login.dat` are refused
with a non-zero return and write nothing; normal names, dotted names such
as `v1.2`, and paths into an existing subfolder work), `get_clock_real`,
`get_color_info`/`get_color_rgba`, `get_player_colors`,
`get_joint_colors`, `set_joint_color`/`set_joint_force_color`/
`set_joint_relax_color`, `set_gradient_color`/
`set_gradient_primary_color`/`set_gradient_secondary_color` (see
"Player colors & color catalog" above), and `perror` (error-log line,
no require needed).
`system/system_defines.lua` documents globals like `FONTS`, `ARG`,
`WIN_W`/`WIN_H` and hook names. Note `add_hook` is provided by Lua
startup code, not the native registry.

## Compatibility

- Do not modify the shipped `system/` scripts; put custom code in your
  own file under `data/script/`.
- Never rename or remove existing `UIElement` options/APIs; the facade
  and documented additions above are additive and backwards compatible.
