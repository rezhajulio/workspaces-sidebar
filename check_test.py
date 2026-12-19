import re
import tomllib
from pathlib import Path

# Base dir detection for repo root vs plugin dir / worktree
base_dir = Path("tern-workspaces") if Path("tern-workspaces/plugin.toml").exists() else Path(".")
manifest_path = base_dir / "plugin.toml"
assert manifest_path.exists(), "manifest missing"
manifest = tomllib.loads(manifest_path.read_text())
assert manifest["id"] == "workspaces-sidebar"
assert manifest["schema"] == 1
assert manifest["window"] == "window.luau"

win_source = (base_dir / "window.luau").read_text()
ui_source = (base_dir / "ui.luau").read_text()
css_source = (base_dir / "sidebar.css").read_text()
format_source = (base_dir / "format.luau").read_text()

# Native window mount manifest entry: slot is passed to tern.ui.mount, not the manifest
# (`[ui.<name>] slot = "sidebar.panel"` is rejected as not a pane slot).
ui_entries = manifest.get("ui", {})
assert "sidebar" in ui_entries, "missing [ui.sidebar] manifest entry"
entry = ui_entries["sidebar"]
assert entry.get("entry") == "ui.luau", "ui.sidebar.entry must be ui.luau"
assert entry.get("styles") == ["sidebar.css"], "ui.sidebar.styles must list sidebar.css"
assert "slot" not in entry, "window slots are passed to tern.ui.mount, not [ui.<name>]"
assert (base_dir / "ui.luau").exists(), "missing ui.luau bundle"
assert (base_dir / "sidebar.css").exists(), "missing sidebar.css"
assert not (base_dir / "view.luau").exists(), "obsolete canvas view must be removed"

# Window wiring: native mount and snapshot push.
assert 'tern.ui.mount(MOUNT_ID' in win_source, "missing tern.ui.mount"
assert 'slot = SLOT' in win_source and 'local SLOT = "sidebar.panel"' in win_source, "missing sidebar.panel slot"
assert 'ui = UI_ENTRY' in win_source and 'local UI_ENTRY = "sidebar"' in win_source, "missing ui entry name"
assert 'tern.ui.update' in win_source, "missing tern.ui.update push"
assert 'tern.ui.unmount' in win_source, "missing tern.ui.unmount"
assert "local function build_snapshot(" in win_source, "missing model snapshot builder"
assert "event = function(ev, ecx)" in win_source, "missing mount event handler"
assert 'closed = function(reason, cerr, _ecx)' in win_source, "missing mount closed handler"
assert "cx.canvas:open({" not in win_source, "per-tab canvas mounting path must be removed"
assert 'tern.on("canvas_action"' not in win_source, "old canvas action handler must be removed"
assert 'require("./view")' not in win_source, "window must not require canvas view"
assert "cx.canvas:set(" not in win_source, "canvas refresh path must be removed"

# Bundle shape and primitives.
for fn in ("mount = function(ui, model)", "update = function(ui, model)", "event = function(ui, ev)", "unmount = function(_ui)"):
    assert fn in ui_source, f"missing bundle {fn}"

for needle in (
    "ui.el(",
    "ui.text(",
    "ui.icon(",
    "ui.attr(",
    "ui.classes(",
    "ui.bind(",
    "ui.drag(",
    "ui.menu(",
    "ui.motion(",
    "ui.send(",
    'data-drop-accept',
    '"drop"',
    '"contextmenu"',
    '"menu"',
    'ui.remove(',
    'ui.insert(',
):
    assert needle in ui_source, f"missing ui.luau primitive {needle}"

# Dragged tab payload, drop zones, context menus and action forwarding.
assert '"t:" .. tostring(id)' in ui_source, "tab drag payload must carry the tab id"
assert 'data-drop-accept"' in ui_source, "drop zones must declare data-drop-accept"
assert '"drop_tab:"' in ui_source and '"drop_ws:"' in ui_source, "drop handler must forward move/order actions"
assert '"order_tab:"' in win_source or 'kind == "order_tab"' in win_source, "missing order action"
assert 'ui.menu(' in ui_source and 'destructive = true' in ui_source, "missing context menus"

# Action names accepted by the window bundle event handler.
for action in (
    "switch_ws",
    "switch_tab",
    "fold",
    "new_ws",
    "new_tab",
    "close_ws",
    "rename_ws",
    "lock_ws",
    "close_tab",
    "rename_tab",
    "color_tab",
    "move_tab",
    "move_here",
    "cancel_move",
    "drop_tab",
    "drop_ws",
    "unpark",
):
    assert f'kind == "{action}"' in win_source, f"window missing bundle action {action}"

# UI content: workspace headers, tabs, parked panes, status badges and buttons.
for needle in (
    "ws-head",
    "ws-strip",
    "ws-tab",
    "ws-badge",
    "ws-parked",
    "ws-new",
    "Move here",
    "Cancel move",
    "Parked (",
    '"branch"',
    '"lock"',
    '"pen"',
    '"plus"',
    '"x"',
    "color_labels_enabled",
    "action_buttons_enabled",
    "color_tags_enabled",
):
    assert needle in ui_source or needle in win_source, f"missing sidebar UI piece {needle}"

# Style uses Tern theme tokens, no canvas layout transitions.
assert "--t1" in css_source and "--accent" in css_source and "--r-chip" in css_source, "CSS must use theme tokens"
assert "transition = \"layout\"" not in win_source and "transitionMs" not in win_source, "old canvas layout transition must be gone"

# Snapshot model fields consumed by the bundle.
for field in (
    "sessions = snap_sessions",
    "tabs = snap_tabs",
    "parked = snap_parked",
    "host_count = host_count",
    "moving_tab = moving_tab",
    "in_move_mode = in_move_mode",
    "show_buttons = show_buttons",
    "show_tags = show_tags",
    "show_labels = show_labels",
):
    assert field in win_source, f"snapshot missing {field}"

# Verify plugin.toml version matches latest CHANGELOG heading
changelog = (base_dir / "CHANGELOG.md").read_text()
latest_ver = re.search(r"## \[([0-9.]+)\]", changelog)
assert latest_ver is not None, "latest changelog version not found"
assert latest_ver.group(1) == manifest["version"], f"version mismatch: {latest_ver.group(1)} vs {manifest['version']}"

# Verify Tern 0.9.7 API wiring retained
for needle in ('tern.on("agent_state"', 'tern.on("agent_finished"', 'tern.on("budget"', "cx:prompt(", "cx:pick("):
    assert needle in win_source, f"missing {needle}"
assert 'cx:command("rename_session")' not in win_source

# Verify Tern 0.9.8 API wiring retained (without per-tab canvas rails)
assert 'tern.on("session_ended"' in win_source, "missing session_ended"
assert "SessionEndedEvent" in win_source
assert 'tern.kv.set("fold_" .. ev.session, nil)' in win_source
assert 'id = "toggle_action_buttons"' in win_source, "missing toggle_action_buttons in window.luau"
assert 'tern.on("canvas_resized"' not in win_source, "canvas_resized listener must be removed"
assert "ratio_sync_target" not in win_source, "dead ratio sync helpers must be removed"
assert "snap_to_target(" not in win_source, "old canvas snap guard must be removed"
assert "syncing_ratios" not in win_source, "old canvas resize guard must be removed"

# Track 1/3 behavior retained.
assert "not (cur == true)" in win_source, "labels toggle default must start false"
assert 'tern.kv.get("color_labels_enabled") == true' in win_source, "color labels default must be false"
assert "pinfo.file" not in format_source and 'kind == "docs"' not in format_source, "nonexistent PaneInfo fields"
assert "pinfo.path" in format_source, "non-shell path fallback missing"
assert "local moved, mferr = move_tab_to_session(ncx" in win_source, "palette move must surface errors"
assert "if foreign_left then" in win_source, "partial move must keep source visible"
assert "some blocks stayed behind" in win_source, "partial move must be reported"
assert 'id = "move_tab_up"' in win_source, "missing move_tab_up command"
assert 'id = "move_tab_down"' in win_source, "missing move_tab_down command"
assert "order_tab(" in win_source, "missing order_tab call in window.luau"
assert "move_to_new_tab(" in win_source, "missing move_to_new_tab call in window.luau"
assert "check_notifications" in win_source and "cx:notify(" in win_source, "missing background notifications"
assert 'tern.on("notification_action"' in win_source, "missing notification_action handler"
assert 'cx.session:clear_alert(' in win_source, "missing clear_alert"
assert 'id = "rename_tab"' in win_source and "name_tab(" in win_source, "missing rename tab"
assert 'id = "switch_any"' in win_source and "group = group" in win_source, "missing fuzzy switcher"

# Verify Tern native widget bar wiring retained.
assert "tern.chrome.widget(WIDGET_ID" in win_source, "widget must register via WIDGET_ID"
assert 'local WIDGET_ID = "workspaces"' in win_source, "missing WIDGET_ID constant"
assert 'name = "Workspaces"' in win_source, "missing widget name"
assert 'description = "Current workspace & tab count"' in win_source, "missing widget description"
assert 'styles = { "text" }' in win_source, "missing widget styles"
assert "render = function(_pane: StatusPaneInfo?): WidgetView?" in win_source, "missing widget render signature"
assert 'tern.on("widget_action"' in win_source, "missing widget_action handler"
assert "ev: WidgetActionEvent" in win_source, "widget_action must annotate WidgetActionEvent"
assert 'command = "plugin.workspaces-sidebar.toggle"' in win_source, "missing widget click command"
assert "card = rows" in win_source, "missing widget hover card rows"
assert "WidgetCardRow" in win_source, "missing WidgetCardRow rows"
assert "WidgetCardButton" in win_source, "missing WidgetCardButton actions"
assert "pcall(update_widget, cx)" in win_source, "missing update_widget refresh wiring"
assert "cached_widget" in win_source, "missing cached widget snapshot"
assert "^ws%-(%d+)$" in win_source, "row id must carry session id"
assert "#rows < 32" in win_source, "card must cap at 32 rows"
assert "attn_total" in win_source, "missing widget attention counts"
assert "ws-hosts" in win_source, "missing multi-host widget row"
assert "Parked" in ui_source and "unpark" in win_source, "missing parked pane visibility"

# Action string parser used by the window's bundle event handler.
action_re = re.compile(r"^([a-zA-Z_]+):?(.*)$")
for act, kind, rest in (
    ("switch_tab:42", "switch_tab", "42"),
    ("drop_tab:7:3:12", "drop_tab", "7:3:12"),
    ("color_tab:9", "color_tab", "9"),
    ("new_ws", "new_ws", ""),
):
    m = action_re.match(act)
    assert m is not None and m.group(1) == kind and m.group(2) == rest

# Review fixes (0.4.1)
assert 'key_id(key, "wschev")' in ui_source, "click dispatch must use key_id parsing"
assert "#keys, 1, -1" in ui_source or "for i = #keys, 1, -1" in ui_source, "reorder must iterate in reverse"
assert 'ui.shortcut("root", "escape"' in ui_source, "missing scoped Escape shortcut"
assert 'ui.confirm(' in ui_source, "missing close confirmation"
assert "mount_fail_count" in win_source, "missing mount failure backoff"
assert "attn_seeded" in win_source, "missing notification seed on first poll"
assert "sorted_tabs" in win_source, "snapshot tabs must be sorted by position"
assert "name_tab(new_tab, src_name)" in win_source, "move must carry tab name"
assert "color_tab(new_tab, src_color)" in win_source, "move must carry tab color"
# Re-review fixes (0.4.2)
assert "mount_healthy_ticks" in win_source, "mount failure count must reset only after healthy ticks"
assert "pairs(wait_by_session)" in win_source, "widget pill must include global attention counts"
assert "request_close_ws(ui, sid)" in ui_source, "inline close must share confirm helper"
assert "S.in_move_mode" in ui_source, "Escape/focus must react only to move-mode transitions"
assert "shift-click a tab row" not in (base_dir / "README.md").read_text(), "stale README reorder text"
print("ok")
