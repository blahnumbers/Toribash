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
  `/ls <name>.lua`, or — in dev automation — the `--script <name>` flag
  (see "Automation bridge" below). Reloading with `/ls <name>.lua`
  unloads the previous copy of a script first.
- **Language:** Lua 5.1. No `goto`, no integer division, no bitwise
  operators; varargs use the legacy `arg` table inside hook callbacks.
- **Launch arguments:** text after the filename in `/ls <name>.lua args`
  is available as the global string `ARG` (the legacy `parse_file` path
  sets `ARG1` instead). Treat both as possibly `nil`/empty:
  `local arg = ARG or ARG1 or ""`. A common pattern is
  `/ls myscript.lua exit` to destroy a previously created UI.
- **Sandbox restrictions** (enforced at Lua startup):
  - `os.execute`, `io.popen`, `os.exit`, `os.getenv`, `os.remove`,
    `os.rename`, `os.setlocale` and `package.loadlib` are removed;
    `package.cpath` is emptied, so no C modules can be loaded.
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
- Widgets: `scope:panel(opts)`, `scope:label(opts)`,
  `scope:button(opts)` (`onClick`), `scope:textInput(opts)`
  (`value`/`text`, `onChange`, `onEnter`),
  `scope:toggle(opts)` / `scope:checkbox(opts)` (boolean `value`,
  `onChange`), `scope:slider(opts)` (`min`, `max`, `step`, `value`,
  `onChange`; `:increment()`/`:decrement()`/`:setRange()`),
  `scope:dropdown(opts)` / `scope:select(opts)` (`options` = strings or
  `{ value, label, id, disabled }`, `value`, `placeholder`, `onChange`;
  `:openList()`/`:closeList()`/`:isOpen()`/`:selectIndex(i, fire)`),
  `scope:list(opts)` / `scope:scrollList(opts)` / `scope:listView(opts)`
  (`items`, `rowHeight`, `padding`, `onSelect(value, index, elem)`,
  `onChange(value, elem)`; vertical scrolling with mouse wheel,
  `:scrollBy(n)`, `:setScroll(n)`, `:scrollToItem(i)`, `:getScroll()`,
  `:getMaxScroll()`), `scope:modal(opts)` (`title`, `message`, `open`,
  `closeOnBackdrop`, `:open()`/`:close()`/`:isOpen()`/`:cleanup()`,
  `modal.backdrop`), `scope:confirm(opts)` (`confirmText`,
  `cancelText`, `onConfirm`, `onCancel`, button ids `id.."__confirm"`
  and `id.."__cancel"`), `scope:tooltip(opts)` (`text`, `target`
  element/id, `:showTooltip()`/`:hideTooltip()`/`:setText()`;
  auto-shows while an interactive target is hovered/focused),
  `scope:window(opts)` (`title`, `draggable` default true, `showClose`,
  `onMove`, `onClose`; drag to move, `:open()`/`:close()`/`:setTitle()`),
  and `scope:create(elementOpts)` / `scope:element(opts)` for a raw
  `UIElement`. Extra options are passed through to `UIElement.new` (see
  UIELEMENT.md). Widgets support `:getValue()`/`:setValue(v, fire?)` and
  `:getText()`/`:setText(text)` for inspection and automation.
- `scope:addHook(event, fn, name?)` registers a hook that `cleanup()`
  removes; `scope:cleanup()` kills all elements and hooks of the scope.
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
  `basic_panel.lua`, `window_list.lua`, and `confirm_dialog.lua`. In-game
  test examples live in the repository root under `tests/lua/ingame/`
  (for example `test_panel.lua`, run through `tests/lua/run_ingame.py`).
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
- Per element: `:getBounds()`, `:getState()`, `:getText()`/`:setText(t)`,
  `:getValue()`/`:setValue(v)`, `:getChildren()`.
- Synthetic actions (for tests/automation):
  `:click()`, `:rightClick()`, `:hover()`, `:focus()`, `:typeText(s)`.
- Low-level injectors when you must simulate raw input:
  `UIElement.injectMouseMove/injectMouseDown/injectMouseUp/injectClick`,
  `UIElement.injectKeyDown/injectKeyUp/injectText`.

Synthetic clicks return `false` for hidden, destroyed or inactive
elements — check the return value instead of assuming the handler ran.

## Testing & errors

- Test helper: `require("toriui.uitest")` — assertions
  (`assert`, `assertTrue`, `assertEqual`, `assertNotEqual`,
  `assertNear`, `assertContains`), a runner (`run`, `runAll`, `report`,
  `reset`, `results`), and UI helpers (`find`, `mustFind`, `tree`,
  `snapshot`, `click`, `hover`, `rightClick`, `focus`, `typeText`,
  `setText`, `getText`, `getValue`, `setValue`, `waitFrames`/`after`,
  `findInTree`, `dump`, `log`). The test helpers are test-only code kept
  out of shipped game data: source lives at
  `tests/lua/support/toriui/uitest.lua` and `tests/lua/run_ingame.py`
  installs it into the temporary test runtime as `toriui/uitest.lua`.
  Typical shape:

  ```lua
  local T = require("toriui.uitest")
  T.run("close button", function()
    local btn = T.mustFind("close_btn")
    T.assertTrue(btn.displayed, "close button exists")
    T.assertEqual(T.click("close_btn"), true)
    T.assertTrue(UIElement.find("close_btn") == nil, "close handler ran")
  end)
  print(T.report())
  ```

  Use `T.waitFrames(n, callback)` for checks that depend on a later frame
  (callbacks run asynchronously; they do not block).
  For the in-game test runner, pass `{ exit = true }` as the second
  argument to `T.runAll(tests, { exit = true })` (or call
  `T.finish(passed, failed)` with the test counts):
  under `--test` in a `TB_TESTS` test build the game exits with code 0
  when all tests pass and 1 when any fail or none ran. Without `--test`
  or in a release build, `T.finish` is a no-op.
  See `tests/lua/ingame/test_panel.lua`, `tests/lua/ingame/uitest_smoke.lua`
  and `tests/lua/run_ingame.py` in the repository root; the headless
  suite runs via `tests/lua/run.sh` / `make test-lua` (benchmark:
  `tests/lua/bench_ui_perf.lua`).
  Check `tests/lua/support/toriui/uitest.lua` for exact signatures.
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

## Native API

Native C++ functions available to Lua 5.1 scripts are listed in
[NATIVE_API.md](NATIVE_API.md) (generated from `src/lua_wrapper.cpp` /
`src/lua_util.cpp`; regenerate with `python3 src/gen_lua_api.py` or
`make lua-api-docs`). Test-only natives are marked conditional
(`#ifdef TB_TESTS`) and are not registered in release builds: they include
`agent_request_quit([exit_code])`, `agent_report_result(passed, failed)`,
`agent_test_mode()`, and `set_window_size(width, height)`.
Frequently used ones: `set_color`, `draw_quad`, `draw_disk`,
`draw_text_angle_scale`, `get_string_length`, `generate_font`,
`load_texture`/`unload_texture`, `get_window_size` /
`get_window_safe_size`, `get_option`/`set_option`, `get_world_state`,
`get_game_rules`, `run_frames`, `screenshot` (creates `screenshots/`
automatically; file content follows build/filetype, e.g. BMP when PNG
screenshots are not compiled in), `get_clock_real`.
`system/system_defines.lua` documents globals like `FONTS`, `ARG`,
`WIN_W`/`WIN_H` and hook names. Note `add_hook` is provided by Lua
startup code, not the native registry.

## Automation bridge (dev mode)

Requires a **test build with `TB_TESTS` defined** (`GCC_PREPROCESSOR_DEFINITIONS='$(inherited) TB_TESTS=1'`
on macOS; see `tests/lua/README.md`). Release builds compile out the
`--agent` / `--script` / `--test` flags, the `TORIBASH_*` environment
overrides, the Lua test natives (`agent_*`, error log, clock override,
`set_window_size`), and the runtime/preference overrides. Never define
`TB_TESTS` in release build files or workflows.

Launch the **direct game binary** (not via Steam, which may drop
command-line arguments) with:

```sh
/path/to/toribash --agent --script myscript.lua
# also: --script=myscript.lua, or env TORIBASH_AGENT=1 / TORIBASH_SCRIPT=...
# test runner (implies --agent + script + test mode):
/path/to/toribash --test myscript.lua
# also: --test=myscript.lua, or env TORIBASH_TEST=1 TORIBASH_SCRIPT=myscript.lua
```

Test builds also honour `TORIBASH_PREFS_PATH` (redirects the preferences
path), `TORIBASH_TEST_CWD=1` (keeps the working directory instead of
switching to the app bundle on macOS), and `TORIBASH_TEST=1`; use them
(or `tests/lua/run_ingame.py`) so test runs never touch a real player
profile. Headless Lua tests live under `tests/lua/` (see
`tests/lua/README.md`).

With `--agent`, the game speaks JSON-lines over stdio (stdin = requests,
stdout = one JSON response per line). Requests:
`{"id": <any>, "cmd": "<name>", "params": {...}}` (`method` is also
accepted for `cmd`); responses:
`{"id": <same>, "ok": true, "result": ...}` or
`{"id": ..., "ok": false, "error": {"message": "...", "code": "..."}}`.

```json
{"id": 1, "cmd": "ping"}
{"id": 2, "cmd": "ui.tree"}
{"id": 3, "cmd": "ui.click", "params": {"id": "close_btn"}}
{"id": 4, "cmd": "lua.eval", "params": {"code": "return get_window_size()"}}
```

Commands: `ping`/`status` (includes `testMode`), `script.load`
(`params.path`), `script.reload`, `script.unload`, `lua.eval`
(`params.code`), `ui.tree`, `ui.find`, `ui.click`, `ui.hover`,
`ui.focus`, `ui.type`, `ui.text`/`ui.get_text`, `ui.set_text`,
`ui.value`/`ui.get_value`, `ui.set_value`, `ui.state`, `ui.select`
(`params.value` or `params.index`, `params.fire` default true),
`ui.open`/`ui.close` (dropdowns, modals, windows, tooltips),
`ui.scroll` (`params.delta` or `params.offset` for lists),
`input.mouse_move`, `input.mouse_button`, `input.click`, `input.key`,
`input.text`, `frame.wait`, `frame.now`, `clock.get`/`clock.set`/
`clock.advance`/`clock.reset`, `log.tail`, `log.clear`, `screenshot`
(`params.filename`), `window.size`, `window.resize` (`params.width`,
`params.height`), `hooks.list`, `options.get`/`options.set`,
`game.state`, `quit`/`app.quit` (`params.code` → process exit code) —
plus aliases and extras (e.g. `help`, `ui.right_click`, `game.step`);
send `{"cmd": "help"}` for the full list. `input.*` coordinates are logical
UI coordinates (same space as `ui.tree` bounds) and dispatch through the
same hook dispatcher as real input. `window.resize` uses the deferred
resolution path (`dsResolutionDeferred`; the game reloads graphics/
display on the next frame, which can unload script hooks like any normal
resolution change). The Lua side lives at
`tests/lua/support/toriui/agent.lua` in the repository root and is
installed into the test runtime as `toriui/agent.lua` by
`tests/lua/run_ingame.py` (test-only code, not shipped with the game).
This is a local, stdio-only dev/testing channel — it binds no network
socket — and only exists in `TB_TESTS` test builds.

## Compatibility

- Do not modify the shipped `system/` scripts; put custom code in your
  own file under `data/script/`.
- Never rename or remove existing `UIElement` options/APIs; the facade
  and agent APIs above are additive and backwards compatible.
