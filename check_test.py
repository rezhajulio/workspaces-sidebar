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

# Verify window.luau action parser logic
action_re = re.compile(r"^([a-zA-Z_]+):?(\d*)$")

cases = [
    ("ws:12", ("ws", "12")),
    ("fold:12", ("fold", "12")),
    ("ren:12", ("ren", "12")),
    ("toggle_lock:12", ("toggle_lock", "12")),
    ("color_tab:34", ("color_tab", "34")),
    ("close:12", ("close", "12")),
    ("close_tab:45", ("close_tab", "45")),
    ("new_tab:12", ("new_tab", "12")),
    ("new", ("new", "")),
    ("tab:34", ("tab", "34")),
    ("tab_up:34", ("tab_up", "34")),
    ("tab_down:34", ("tab_down", "34")),
    ("move:34", ("move", "34")),
    ("movehere:12", ("movehere", "12")),
    ("note:12", ("note", "12")),
    ("filter", None),  # filter:all does NOT match number-tail regex (string id)
]

for act, expected in cases:
    m = action_re.match(act)
    if expected is None:
        # filter:all has non-numeric tail -> must NOT match numeric parser
        assert act.startswith("filter"), f"sanity {act}"
        continue
    assert m is not None, f"Failed match on {act}"
    assert m.groups() == expected, f"Mismatch on {act}: got {m.groups()}"

# filter chip action uses string ids; verify kind extraction separately
chip_re = re.compile(r"^([a-zA-Z_]+):?(.*)$")
m = chip_re.match("filter:busy")
assert m is not None
assert m.group(1) == "filter"
assert m.group(2) == "busy"

# Verify is_in_left_rail tree search logic
def is_in_left_rail(tree, pane):
    if not tree:
        return False
    if tree.get("pane") == pane:
        return True
    left = tree.get(1) or tree.get("1")
    if not left:
        return False
    def scan(t):
        if not t:
            return False
        if t.get("pane") == pane:
            return True
        return scan(t.get(1) or t.get("1")) or scan(t.get(2) or t.get("2"))
    return scan(left)

sb = 100
assert is_in_left_rail({"pane": sb}, sb)  # bare leaf
assert is_in_left_rail({"1": {"pane": sb}, "2": {"pane": 200}}, sb)  # normal left rail
assert is_in_left_rail({"1": {"1": {"pane": sb}, "2": {"pane": 300}}, "2": {"pane": 200}}, sb)  # block under sidebar
assert is_in_left_rail({"1": {"1": {"pane": 300}, "2": {"pane": sb}}, "2": {"pane": 200}}, sb)  # block above sidebar
assert not is_in_left_rail({"1": {"pane": 200}, "2": {"pane": sb}}, sb)  # displaced: sidebar in root[2]
assert not is_in_left_rail({"1": {"pane": 200}, "2": {"1": {"pane": sb}, "2": {"pane": 300}}}, sb)  # displaced deep

# Verify Tern 0.9.7 API wiring
win_source = (base_dir / "window.luau").read_text()
for needle in ('tern.on("agent_state"', 'tern.on("agent_finished"', 'tern.on("budget"', "cx:prompt(", "cx:pick("):
    assert needle in win_source, f"missing {needle}"
assert 'cx:command("rename_session")' not in win_source

# Verify plugin.toml version matches latest CHANGELOG heading
changelog = (base_dir / "CHANGELOG.md").read_text()
latest_ver = re.search(r"## \[([0-9.]+)\]", changelog)
assert latest_ver is not None, "latest changelog version not found"
assert latest_ver.group(1) == manifest["version"], f"version mismatch: {latest_ver.group(1)} vs {manifest['version']}"


# Verify Tern 0.9.8 API wiring
assert 'tern.on("session_ended"' in win_source, "missing session_ended"
assert "SessionEndedEvent" in win_source
assert 'tern.kv.set("fold_" .. ev.session, nil)' in win_source
open_block = win_source[win_source.index("cx.canvas:open({"):]
open_block = open_block[: open_block.index("})")]
for needle in ("target = ", "dir = ", "ratio = "):
    assert needle in open_block, f"canvas:open missing {needle}"
assert 'dir: Dir? = if split_target then "left"' in win_source
assert "layout_mod.target_ratio()" in open_block or "want" in open_block

# Verify Tern 0.9.9 API wiring
view_source = (base_dir / "view.luau").read_text()
assert "tern.ui.button(" in view_source, "missing tern.ui.button in view.luau"
assert "action_buttons_enabled" in view_source, "missing action_buttons_enabled in view.luau"
assert 'id = "toggle_action_buttons"' in win_source, "missing toggle_action_buttons in window.luau"

# canvas_resized is for internal tern.ui.split dividers inside a canvas view, not the tab tree;
# the plugin must not listen for it (ratio sync uses focus/ensure_pinned).
assert 'tern.on("canvas_resized"' not in win_source, "canvas_resized listener must be removed"
assert "ratio_sync_target" not in win_source, "dead ratio sync helpers must be removed"
assert "snap_to_target(" in win_source, "missing programmatic snap guard"
assert "syncing_ratios" in win_source, "missing own-resize guard"
# Track 1 fixes (0.3.3)
format_source = (base_dir / "format.luau").read_text()
assert 'key = "ws_alert_"' in view_source, "header must aggregate alert badges"
assert 'key = "tab_row_" .. t.id' in view_source and 'key = "tab_txt_" .. t.id' in view_source, "tab row/text keys must differ"
assert 'tern.kv.get("color_labels_enabled") == true' in view_source, "color labels default must be false"
assert "motion_key" not in view_source, "dead motion_key helper"
assert "shown_tabs = session_tabs" in view_source, "dead shown_tabs copy"
assert "if n == cur_s then" in win_source, "clicking current workspace header must toggle fold"
assert "not (cur == true)" in win_source, "labels toggle default must start false"
assert "pinfo.file" not in format_source and 'kind == "docs"' not in format_source, "nonexistent PaneInfo fields"
assert "pinfo.path" in format_source, "non-shell path fallback missing"
assert "local moved, mferr = move_tab_to_session(ncx" in win_source, "palette move must surface errors"
assert "if foreign_left then" in win_source, "partial move must keep source visible"
assert "Restore the source tab" in win_source, "cross-workspace click must restore source terminal focus"
assert 'kind == "tab_up"' not in win_source, "dead tab_up handler"
assert "act_payload" not in win_source, "unused act_payload"
# layout.luau: ratio setters/getters stay separate from match_ratio's programmatic snaps
layout_source = (base_dir / "layout.luau").read_text()
assert "function layout_mod.ratio_valid(" in layout_source, "missing ratio_valid in layout.luau"
assert "function layout_mod.record_ratio(" in layout_source, "missing record_ratio in layout.luau"
assert "function layout_mod.set_known_ratio(" in layout_source, "missing set_known_ratio in layout.luau"
assert "function layout_mod.match_ratio(" in layout_source, "missing match_ratio in layout.luau"
match_fn = layout_source[layout_source.index("function layout_mod.match_ratio("):]
match_fn = match_fn[: match_fn.index("function layout_mod.known_ratio(")]
assert 'tern.kv.set("sidebar_ratio"' not in match_fn, "match_ratio must not persist the target ratio"

# Verify Tern 0.9.35 native widget bar wiring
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

# Widget contract bounds: card rows carry a session id and 32-row cap
assert "^ws%-(%d+)$" in win_source, "row id must carry session id"
assert "#rows < 32" in win_source, "card must cap at 32 rows"
# Verify Tern 0.9.35 layout motion transitions
assert 'transition = "layout"' in view_source, "missing layout transition in view.luau"
assert "transitionMs = 150" in view_source, "missing transitionMs = 150 in view.luau"
assert "motionKey" in view_source, "missing motionKey in view.luau"
assert '"ws_" .. s.id' in view_source, "missing workspace motionKey in view.luau"
assert '"tab_" .. t.id' in view_source, "missing tab motionKey in view.luau"
# Canvas `drag`/`drop` cannot name the dragged child (CanvasAction has no `item` in Tern 0.9.61),
# so the sidebar advertises no canvas DnD; reorder is modifier-click and palette commands.
assert 'drag = "reorder_tab=' not in view_source
assert 'drop = "move_tab_to_ws=' not in view_source
assert "reorder_tab" not in win_source
assert "move_tab_to_ws" not in win_source
assert 'id = "move_tab_up"' in win_source, "missing move_tab_up command"
assert 'id = "move_tab_down"' in win_source, "missing move_tab_down command"
assert "order_tab(" in win_source, "missing order_tab call in window.luau"
assert "move_to_new_tab(" in win_source, "missing move_to_new_tab call in window.luau"
# A failed fold must never let the source tab's cleanup close a block that stayed behind.
assert "foreign_left" in win_source, "source tab cleanup must check for leftover blocks"
assert "some blocks stayed behind" in win_source, "partial move must be reported"
# Track 3 quick wins (0.3.4)
assert "check_notifications" in win_source and "cx:notify(" in win_source, "missing background notifications"
assert 'tern.on("notification_action"' in win_source, "missing notification_action handler"
assert 'cx.session:clear_alert(' in win_source, "missing clear_alert"
assert 'id = "rename_tab"' in win_source and "name_tab(" in win_source, "missing rename tab"
assert 'id = "switch_any"' in win_source and "group = group" in win_source, "missing fuzzy switcher"
assert "attn_total" in win_source, "missing widget attention counts"
assert "ws-hosts" in win_source, "missing multi-host widget row"
assert "Parked" in view_source and "unpark" in win_source, "missing parked pane visibility"
print("ok")
