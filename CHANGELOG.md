# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html)
and [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/).

## [0.4.2] - 2026-12-20
### Bug Fixes (re-review of 0.4.1)
- **window**: async mount faults now hit the backoff cap — failure count resets only after a healthy update, mount event, sustained ticks, or manual re-enable (no 4 Hz remount loop)
- **window**: widget pill shows global waiting/alert attention again while hover-card rows keep per-workspace counts; removed duplicate shadowed `attn_total`
- **window**: `close_tab` handler uses one tabs snapshot and drops the dead loop; toggle no longer calls `ensure_pinned` + `refresh` back-to-back
- **ui**: inline `✕` workspace close shares `request_close_ws` with the context menu, so busy/waiting workspaces confirm before closing
- **ui**: Escape shortcut registration and root focus fire only on `in_move_mode` transitions, not every poll
- **docs**: README reorder instructions now match drag + palette behavior
## [0.4.1] - 2026-12-20

### Bug Fixes (review of 0.4.0)
- **ui**: replace hand-counted `string.sub` click/drop key parsing with `key_id`, fixing dead chevron/+ /rename/lock/close workspace buttons
- **ui**: reverse-order `reorder()` so downward/reverse drags do not scramble rows
- **ui**: Escape uses scoped `ui.shortcut("root", "escape", ...)` (global `tern.bind("esc")` removed — preset rejected it); focus moves to root in move mode
- **ui**: Move-here hides only on the moving tab's own workspace; context-menu Close tab disabled on last tab; closing a busy/waiting workspace asks `ui.confirm`; stale parked nodes pruned; `tab_act_icon` takes visibility (no double class call)
- **window**: snapshot tabs sorted by position, fingerprint includes position + `is_agent`; mount failure backoff (3 tries); notification seeding on first poll, failed commands counted, no session-probing flash on notification click; palette moved name/color copied to new tab; close_tab guards last tab; duplicated consecutive `ensure_pinned`/`refresh` calls removed; icon names fixed; no-op auto-close command removed
- **css**: drag insertion-line styles for `.drop-before` / `.drop-end`
- **docs**: README updated for sidebar.panel, native drag reorder, removed canvas/ratio/split override text
- **tests**: assertions for key parsing, reverse reorder, scoped Escape, confirm, backoff, seeded notifications, sorted snapshot, name/color carry

## [0.4.0] - 2026-12-20

### Features
- **architecture**: migrate the sidebar from one `tern.canvas` pane per tab to Tern 0.9.61's native window-level `sidebar.panel` mount (`tern.ui.mount` + `[ui.sidebar]` `ui.luau` bundle + `sidebar.css`). Native drag-and-drop reorder (`ui.drag` payload), context/row actions, motion, and the shared sidebar across tab switches come with the mount. Removes `view.luau` canvas rendering, per-tab mounting, ratio sync and ghost-tab cleanup

## [0.3.4] - 2026-12-20

### Features
- **notify**: background OS notifications (`cx:notify`) when a pane starts waiting for input or alerts while Tern is inactive; clicking one (`notification_action`) switches to its workspace and focuses the block; notifications clear when the state ends
- **alerts**: `Workspaces: clear alerts` clears alert badges in the current workspace (`cx.session:clear_alert`)
- **rename**: `Workspaces: rename active tab` via `cx:prompt` + `cx.layout:name_tab` (empty restores default)
- **switch**: `Workspaces: switch to tab...` fuzzy picker across all workspaces/tabs, grouped, current flagged
- **widget**: pill and current-workspace row show attention counts (`N?` waiting / `N!` alert with tone); multi-host setups list hosts and states in the card
- **parked**: current workspace lists parked panes (`⏸ Parked (N)`) with click-to-unpark (`cx.layout:unpark`)
- **hosts**: workspace headers show a host badge when more than one host is attached

## [0.3.3] - 2026-12-20

### Bug Fixes
- **fold**: clicking the current workspace header now folds/unfolds it; expanded workspaces could not be collapsed before because `fold:<id>` existed only on the collapsed tab-count badge
- **labels**: `Workspaces: toggle color tag labels` and the `color_labels_enabled` default are now `false` as documented; toggling on starts ON
- **headers**: aggregate alert badge (`!`, error tone) now counts `alert` flags next to busy/waiting badges
- **format**: non-shell tabs dispatch on the real `PaneKind` set and read `pinfo.path`/`pinfo.url`/`pinfo.title`; removed nonexistent `pinfo.file` and `kind == "docs"`
- **keys**: tab row `p.key` is `tab_row_<id>` and the inner text key `tab_txt_<id>` (was both `tab_<id>`)
- **move**: palette picker surfaces move failures/partial moves as toasts; a partial move keeps the user on the source session; `model.invalidate()` runs before the leftover-block scan
- **focus**: cross-workspace tab click restores the source tab's terminal before switching, so the old tab is not left focused on its sidebar
- **cleanup**: removed the mismatched `canvas_resized` listener (it covers internal `tern.ui.split` dividers, not the tab tree) and dead ratio-sync helpers, `motion_key`, the `shown_tabs` copy, `act_payload`, and unused `tab_up`/`tab_down` handlers

## [0.3.2] - 2026-12-20

### Bug Fixes
- **move**: a failed `move_to_tab` fold now falls back to `move_to_new_tab` instead of being dropped by the source-tab cleanup; the source tab is closed only when no non-sidebar block remains in it (a leftover block is reported as "some blocks stayed behind" and shown in an error toast, never silently closed)
- **move**: restore the `⇥` badge / **Move here** / `Esc` move mode, because Tern 0.9.61 canvas `drag`/`drop` cannot identify the dragged tab (`CanvasAction` has no `item`)
- **keys**: drop the `Cmd+Alt+Shift+↑/↓` bindings on `move_tab_up` / `move_tab_down`; Tern's preset owns those chords, so the plugin's bindings were ignored. Commands stay in the palette

## [0.3.1] - 2026-12-20

### Bug Fixes
- **drag**: remove canvas `drag`/`drop` props from tab rows and workspace headers. Tern 0.9.61's `canvas_action` does not include the dragged child (`item` is nil, confirmed in `tern.log`: `reorder_tab not understood node=main.1.tab_strip_… item=nil`), so the release was rejected with "Nothing handles “reorder_tab” here" and the row snapped back after ~1.5 s
- **reorder**: add `Workspaces: move active tab up` and `down` palette commands; `Shift`/`Alt`-click reorder on rows and the palette move-to-workspace picker remain

## [0.3.0] - 2026-12-20

### Features
- **widget**: top-bar Workspaces hover card now shows a segmented tabs row for up to 6 workspaces (current one selected) for one-click switching, and a proportional meter under each workspace row showing its relative tab count (Tern 0.9.61 widget card fields)

## [0.2.3] - 2026-12-20

### Bug Fixes
- **move**: moving a tab to another workspace now moves the whole tab as one tab (first block opens the destination tab, the remaining split blocks fold into it) instead of scattering an N-pane tab into N tabs; the source tab's leftover sidebar pane is closed and the shown session is restored correctly
- **move**: drag-drop moves and the palette `move tab to workspace` command share the same whole-tab path
- **types**: regenerate for Tern 0.9.61 (`pane_closed` payload is `PaneLifecycleEvent`; `PaneEvent` is now a pointer event)
- **drag**: `order_tab` is pcall-guarded and unparsed drag/drop events log their fields so a format change is visible in `tern.log`

## [0.2.2] - 2026-12-03

### Bug Fixes
- **layout**: never mark a background tab settled after a `snap_to_target` that could not resize it; the stale `known_ratio` used to read as a user drag on the next focus and revert the saved sidebar width
- **layout**: read the sync target inside the deferred timer so a second divider drag within one frame is not dropped
- **layout**: ignore `focus` ratio writes while a programmatic sync runs, and re-read the split tree after `layout:move` instead of trusting the pre-move snapshot
- **refs**: guard `canvas:set` and `layout:close` against panes that closed mid-pass so one dead pane no longer abandons the rest of the refresh
- **state**: drop `tab_color_<id>`, open-time, ratio memory and `pane_fp` entries when a tab or pane closes
- **attention**: rotate the attention jump past the current tab (skipping the focused pane on the first pass) so pressing it again reaches the next waiting block
- **tabs**: only toast a color change when `color_tab` succeeded
- **perf**: remove the dead `tab_filter` key from the redraw fingerprint

## [0.2.1] - 2026-12-01

### Bug Fixes
- **tabs**: tolerate Tern 0.9.40 raising from `cx.layout:color_tab` on an unknown tab, so a tab that closes between a draw and a click no longer breaks the color cycling action

## [0.2.0] - 2026-11-26

### Features
- **dnd**: adopt native Tern 0.9.35 container `drag` and node `drop` for fluid tab reordering and inter-workspace tab transfers; remove legacy modal `⇥` move button and `moving_tab` state machine
- **motion**: add animated layout transitions with `transition = "layout"` and `motionKey` across workspace containers and tab rows
- **widget**: register native top-bar widget via `tern.chrome.widget` with live tab counts, hover card, and direct switch actions
- **layout**: listen to `canvas_resized` event to track manual divider resizing without timer polling drift

## [0.1.15] - 2026-11-02

### Bug Fixes
- **ui**: preserve bottom `+ Workspace` button visibility when action buttons are toggled off

## [0.1.14] - 2026-11-02

### Features
- **ui**: add `Workspaces: toggle action buttons` command and `action_buttons_enabled` setting to toggle sidebar action buttons (+, ✎, 🔒, ✕, ⇥, + Workspace) for a cleaner minimal look

## [0.1.13] - 2026-11-01

### Features
- **ui**: adopt native Tern 0.9.9 `tern.ui.button` for all action controls (`+`, `✎`, `🔒`, `🔓`, `✕`, `⇥`, `+ Workspace`), adding proper cursor feedback, accessibility tooltips, and hover states

## [0.1.12] - 2026-10-30

### Features
- **open**: mount the sidebar with native Tern 0.9.8 `CanvasSpec` placement (`target`, `dir = "left"`, `ratio`), so it opens directly at the saved width with no `layout:move` / `match_ratio` resize hops and no flicker; legacy move/resize kept only as fallback when Tern does not place it in the left rail
- **events**: subscribe to `session_ended` to drop the ended session's `fold_<id>` kv entry, invalidate the model cache, update the status segment when that session was shown, and schedule an immediate refresh

## [0.1.11] - 2026-10-29

### Features
- **rename**: use native `cx:prompt` for workspace rename, updating sidebar and status line instantly without modal handover or session switching
- **commands**: add `Workspaces: move tab to workspace...` command powered by native `cx:pick`
- **events**: subscribe to `agent_state` and `agent_finished` to update agent status badges within 30ms in addition to polling
- **telemetry**: subscribe to `budget` event to log plugin hook pause and resume transitions
- **status**: return pre-allocated status segment in `tern.chrome.status` callback to eliminate garbage collection churn within the 4ms budget

## [0.1.10] - 2026-10-29

### Performance Improvements
- **events**: defer `ensure_pinned` and `refresh` in `tern.on("focus")` via `schedule_refresh`, eliminating 50ms hook budget timeouts during rapid tab switching

## [0.1.9] - 2026-10-29

### Bug Fixes
- **model**: set `cache_valid = true` after populating `model.mine` so per-cycle memoization actually activates across `is_mine` calls
- **flags**: decouple `cache_flags` memoization check from `cache_valid` flag to eliminate redundant `cx.agents:list()` sweeps during `fingerprint` and `build`
- **cleanup**: rewrite `auto_close_empty_tabs` from full-tree layout walks to pane-membership counts, reducing execution time from 23.8ms to 1.0ms
- **render**: track per-pane fingerprints (`pane_fp`) and update active pane immediately while batching background panes, eliminating 50ms hook budget timeouts on multi-tab workspaces

## [0.1.8] - 2026-10-25

### Performance Improvements
- **events**: debounce rapid `cwd`, `title`, `command_started`, and `command_finished` lifecycle events through a scheduled timer turn, preventing hook budget exhaustion during shell activity bursts

## [0.1.7] - 2026-10-25

### Bug Fixes
- **pinned**: show the sidebar on a fresh install, as the README documents (`pinned` defaults to `true`). The rail was hidden until the first `Workspaces: toggle sidebar`, because an unset `pinned` key was read as off. Hiding now stores `false` instead of deleting the key. Users who had hidden the sidebar see it once more after this update (#1, #2 by @ankitg12).

## [0.1.6] - 2026-10-25

### Performance Improvements
- **model**: memoize `collect_tab_flags` per cycle so fingerprint, build, and poll share a single query pass
- **poll**: throttle tree layout scans for `auto_close_empty_tabs` and `deduplicate_sidebars` to 1-second intervals
- **events**: remove redundant full-tree layout scans from the hot `focus` handler
- **budget**: reduce total cycle duration from 36.6ms to 15.5ms, well within Tern's 50ms hook budget

## [0.1.5] - 2026-10-13

### Bug Fixes
- **rename**: remove unhoisted helper causing `attempt to call a nil value` crash on workspace rename action (`ren:`)
- **perf**: set poll loop to steady 200ms interval to strictly observe Tern's 50ms timer hook budget

## [0.1.4] - 2026-10-13

### Bug Fixes
- **events**: subscribe to `cwd`, `title`, `command_started`, and `command_finished` lifecycle events so shell directory changes, title updates, and command status markers redraw instantly
- **view**: fingerprint `format.tab_display_name` directly instead of short-circuiting on non-empty terminal title, ensuring path updates trigger canvas redraws
- **format**: resolve fallback working directory from pane info when tab pane points to an uninitialized block
- **rename**: activate high-frequency 50ms polling burst on workspace rename actions and commands to immediately reflect the new name upon submission

## [0.1.3] - 2026-10-13

### Features
- **layout**: support vertical splits (`split_down`) and dragged blocks underneath the pinned sidebar rail
- **layout**: guard `split_right` on the sidebar canvas; redirect horizontal splits to the active terminal pane to prevent narrow rail corruption

### Bug Fixes
- **layout**: replace single-leaf `root[1].pane` check with `layout_mod.is_in_left_rail` so stacked blocks in the left rail survive poll cycles
- **focus**: preserve divider ratio tracking when the left rail contains multiple stacked panes

## [0.1.2] - 2026-10-09

### Documentation
- **docs**: add project `CHANGELOG.md` adhering to Keep a Changelog and Conventional Commits

### Maintenance
- **release**: bump version to `0.1.2`

## [0.1.1] - 2026-10-09

### Bug Fixes
- **view**: replace typed module field annotations with localized declarations to resolve window VM parser failure (`6e2423d`)

### Documentation
- **readme**: embed demo screenshot in README (`9074d65`)

### Maintenance
- **release**: bump version to `0.1.1` (`475241d`)

## [0.1.0] - 2026-10-09

### Features
- **sidebar**: pinned workspace rail mounted to left of every tab using native canvas pane
- **tree**: sessions mapped to workspaces with nested tab trees, active dot markers, and branch glyphs
- **badges**: live status indicators for waiting agents (`?`), busy commands (`◐`), failed commands (`!`), and agent blocks (`◆`)
- **attention**: jump to next tab requiring attention via `Cmd+Alt+Shift+A`
- **navigation**: direct workspace switching with `Cmd+Alt+1..9`
- **colors**: cycling native tab colors with persistence across daemon restarts
- **cleanup**: auto-close empty tabs on shell exit (`Ctrl+D`)
- **layout**: dynamic window width calibration and ratio synchronization across tabs
- **paths**: configurable path formatting (`smart` vs `fish`)
- **perf**: memoized canvas/pane reads per poll cycle for sub-millisecond redraw checks
