--!strict
-- Pinned Workspaces Sidebar for Tern — native `sidebar.panel` window mount.
-- The window half builds a serializable model snapshot and pushes it to the
-- `[ui.sidebar]` bundle; the bundle renders headers/rows, handles clicks,
-- context menus and drag/drop, and forwards semantic actions back here.

local format = require("./format")
local model = require("./model")
local layout_mod = require("./layout")

local MOUNT_ID = "workspaces"
local UI_ENTRY = "sidebar"
local SLOT = "sidebar.panel"
local HOME = tern.getenv("HOME") or ""
local mounted = false
local last_fp: string?
local mount_fail_count = 0
local mount_healthy_ticks = 0
local MAX_MOUNT_FAILURES = 3
local last_mount_error: string?

-- Forward declaration; assigned after the workspace/tab helpers below.
local handle_action: ((cx: WindowCx, act: string) -> boolean?)? = nil

local TAB_COLORS: { TabColor } = {
	"blue", "green", "yellow", "orange", "red", "purple", "teal", "pink"
}

local function next_tab_color(cur: TabColor?): TabColor?
	if not cur then
		return "blue"
	end
	for i, c in TAB_COLORS do
		if c == cur then
			if i < #TAB_COLORS then
				return TAB_COLORS[i + 1]
			else
				return nil
			end
		end
	end
	return "blue"
end

local function build_snapshot(cx: WindowCx): (any, string)
	local tabs = cx.session:tabs()
	local sessions = cx.sessions:list()
	local focused = cx.session:focused()
	local current_tab_id = if focused then cx.session:tab_of(focused) else nil
	local tab_flags = model.collect_tab_flags(cx)

	local ok_hosts, hosts = pcall(function() return cx.hosts:list() end)
	local host_names: { [number]: string } = {}
	local host_count = 0
	if ok_hosts and hosts then
		host_count = #hosts
		for _, h in hosts do
			host_names[h.id] = h.name
		end
	end

	local parked: { PaneInfo } = {}
	local ok_p, panes = pcall(function() return cx.session:panes() end)
	if ok_p and panes then
		for _, p in panes do
			if p.parked and not model.is_mine(cx, p.pane) then
				table.insert(parked, p)
			end
		end
	end

	local moving_tab = tern.kv.get("moving_tab")
	local in_move_mode = moving_tab ~= nil
	local show_buttons = tern.kv.get("action_buttons_enabled") ~= false
	local show_tags = tern.kv.get("color_tags_enabled") ~= false
	local show_labels = tern.kv.get("color_labels_enabled") == true

	local parts: { string } = {
		"mv:" .. tostring(moving_tab or 0),
		"btn:" .. (if show_buttons then "1" else "0"),
		"tag:" .. (if show_tags then "1" else "0"),
		"lbl:" .. (if show_labels then "1" else "0"),
		"hosts:" .. host_count,
		"focus:" .. tostring(current_tab_id or 0),
	}

	local current_session_id: number? = nil
	local snap_sessions: { any } = {}
	for _, s in sessions do
		if s.current then
			current_session_id = s.id
		end
		local collapsed = model.is_session_collapsed(s.id, s.current)
		local tab_count, ws_busy, ws_waiting, ws_alert = 0, 0, 0, 0
		for _, t in tabs do
			if t.session == s.id then
				tab_count += 1
				local f = tab_flags[t.id]
				if f then
					if f.busy then ws_busy += 1 end
					if f.waiting then ws_waiting += 1 end
					if f.alert then ws_alert += 1 end
				end
			end
		end
		local host_name = if host_count > 1 then host_names[s.host] else nil
		table.insert(snap_sessions, {
			id = s.id,
			name = s.name,
			current = s.current,
			locked = s.locked,
			collapsed = collapsed,
			host_name = host_name,
			tab_count = tab_count,
			busy = ws_busy,
			waiting = ws_waiting,
			alert = ws_alert,
		})
		table.insert(
			parts,
			"s"
				.. s.id
				.. ":"
				.. (if s.current then "1" else "0")
				.. ":"
				.. (if s.locked then "L" else "U")
				.. ":"
				.. (if collapsed then "C" else "E")
				.. ":"
				.. s.name
				.. ":"
				.. tab_count
				.. ":"
				.. (host_name or "")
				.. ":"
				.. ws_busy
				.. ":"
				.. ws_waiting
				.. ":"
				.. ws_alert
		)
	end

	local sorted_tabs = {}
	for _, t in tabs do
		table.insert(sorted_tabs, t)
	end
	table.sort(sorted_tabs, function(a, b)
		if (a.position or 0) ~= (b.position or 0) then
			return (a.position or 0) < (b.position or 0)
		end
		return a.id < b.id
	end)
	local snap_tabs: { any } = {}
	for _, t in sorted_tabs do
		local tf = tab_flags[t.id]
		local color = t.color or tern.kv.get("tab_color_" .. t.id)
		local display = format.tab_display_name(t, cx)
		table.insert(snap_tabs, {
			id = t.id,
			session = t.session,
			name = display,
			color = color,
			active = t.id == current_tab_id,
			busy = tf ~= nil and tf.busy or false,
			waiting = tf ~= nil and tf.waiting or false,
			alert = tf ~= nil and tf.alert or false,
			is_agent = tf ~= nil and tf.is_agent or false,
		})
		local flag_str = ""
		if tf then
			flag_str = (if tf.busy then "B" else "")
				.. (if tf.waiting then "W" else "")
				.. (if tf.alert then "A" else "")
				.. (if tf.is_agent then "G" else "")
		end
		table.insert(
			parts,
			"t"
				.. t.id
				.. ":"
				.. t.session
				.. ":"
				.. (color or "")
				.. ":"
				.. flag_str
				.. ":"
				.. (if t.id == current_tab_id then "1" else "0")
				.. ":"
				.. display
				.. ":"
				.. (t.cwd or "")
				.. ":"
				.. (t.position or 0)
		)
	end

	local snap_parked: { any } = {}
	for _, p in parked do
		local title = if p.title and p.title ~= "" then p.title else ("pane " .. p.pane)
		table.insert(snap_parked, { pane = p.pane, title = title })
		table.insert(parts, "p" .. p.pane .. ":" .. title)
	end

	local snapshot = {
		current = current_session_id,
		sessions = snap_sessions,
		tabs = snap_tabs,
		parked = snap_parked,
		host_count = host_count,
		moving_tab = moving_tab,
		in_move_mode = in_move_mode,
		show_buttons = show_buttons,
		show_tags = show_tags,
		show_labels = show_labels,
	}
	return snapshot, table.concat(parts, "|")
end

local function mount_event(ev: any, cx: WindowCx?)
	mount_fail_count = 0
	mount_healthy_ticks = 0
	if not handle_action or not cx then
		return
	end
	if ev.ev ~= "action" then
		return
	end
	local ok, err = pcall(handle_action, cx, ev.value or "")
	if not ok then
		tern.log.warn("workspaces-sidebar: action failed", tostring(err))
	end
end

local refresh_scheduled = false

local function sync_mount(cx: WindowCx)
	if tern.kv.get("pinned") == false then
		if mounted then
			pcall(tern.ui.unmount, MOUNT_ID)
			mounted = false
			last_fp = nil
		end
		return
	end

	model.restore_tab_colors(cx)
	local snapshot, fp = build_snapshot(cx)

	if not mounted then
		if mount_fail_count >= MAX_MOUNT_FAILURES then
			return
		end
		local ok, err = pcall(function()
			tern.ui.mount(MOUNT_ID, {
				ui = UI_ENTRY,
				slot = SLOT,
				model = snapshot,
				event = function(ev, ecx)
					mount_event(ev, ecx)
				end,
				closed = function(reason, cerr, _ecx)
					mounted = false
					last_fp = nil
					mount_healthy_ticks = 0
					if reason == "failed" then
						mount_fail_count += 1
						tern.log.warn("workspaces-sidebar: mount failed", tostring(cerr))
					end
				end,
			})
		end)
		if ok then
			mounted = true
			mount_healthy_ticks = 0
			last_fp = fp
			last_mount_error = nil
		else
			mount_fail_count += 1
			local msg = tostring(err)
			if msg ~= last_mount_error then
				last_mount_error = msg
				tern.log.warn("workspaces-sidebar: mount failed", msg)
			end
		end
		return
	end

	if fp ~= last_fp then
		local ok, err = pcall(tern.ui.update, MOUNT_ID, snapshot)
		if ok then
			last_fp = fp
			mount_fail_count = 0
			mount_healthy_ticks = 0
		else
			local msg = tostring(err)
			if msg ~= last_mount_error then
				last_mount_error = msg
				tern.log.warn("workspaces-sidebar: update failed", msg)
			end
			-- The mount may have been dropped (e.g. another window event); retry next pass.
			mounted = false
			last_fp = nil
			mount_healthy_ticks = 0
		end
	else
		-- Async bundle faults after a synchronous mount success are only proven healthy
		-- after the mount survives several poll cycles without closing.
		mount_healthy_ticks += 1
		if mount_healthy_ticks >= 4 then
			mount_fail_count = 0
		end
	end
end

local function refresh(cx: WindowCx)
	pcall(sync_mount, cx)
end

local ensure_pinned: (cx: WindowCx) -> ()

local function schedule_refresh()
	if refresh_scheduled then
		return
	end
	refresh_scheduled = true
	tern.timer(30, function(cx: WindowCx?)
		refresh_scheduled = false
		if cx then
			model.invalidate()
			pcall(ensure_pinned, cx)
		end
	end)
end

-- `pinned` is unset on a fresh install; only an explicit `false` hides the panel.
function ensure_pinned(cx: WindowCx)
	if tern.kv.get("pinned") == false then
		if mounted then
			pcall(tern.ui.unmount, MOUNT_ID)
			mounted = false
			last_fp = nil
		end
		return
	end
	local ok, err = pcall(sync_mount, cx)
	if not ok then
		tern.log.warn("workspaces-sidebar: ensure_pinned failed", tostring(err))
	end
end

-- Context inheritance helpers
local function current_context(cx: WindowCx): (string, string)
	local focused = cx.session:focused()
	local pinfo = if focused then cx.session:pane(focused) else nil
	local cwd = if pinfo and pinfo.cwd and pinfo.cwd ~= "" then pinfo.cwd else HOME
	local name = format.smart(cwd)
	if name == "~" or name == "terminal" then
		name = "workspace"
	end

	local existing: { [string]: boolean } = {}
	for _, s in cx.sessions:list() do
		existing[string.lower(s.name)] = true
	end
	if existing[string.lower(name)] then
		local idx = 2
		while existing[string.lower(name .. " " .. idx)] do
			idx += 1
		end
		name = name .. " " .. idx
	end

	return cwd, name
end

local function get_session_cwd(cx: WindowCx, session_id: number): string
	for _, t in cx.session:tabs() do
		if t.session == session_id and t.cwd and t.cwd ~= "" then
			return t.cwd
		end
	end
	return HOME
end
-- Moves a whole tab (every block plus its splits) into another session as ONE tab.
-- Never closes the source tab while a non-sidebar block is still in it: a failed fold used to
-- destroy that block when the leftover source tab was closed.
local function move_tab_to_session(cx: WindowCx, tab_id: number, session_id: number): (boolean, string?, number?)
	local ok_cur, cur = pcall(function() return cx.sessions:current() end)
	if not ok_cur or not cur then
		return false, "no current workspace"
	end
	local src_session: number? = nil
	for _, t in cx.session:tabs() do
		if t.id == tab_id then
			src_session = t.session
			break
		end
	end
	if not src_session then
		return false, "tab not found"
	end
	if src_session == session_id then
		return false, "already in that workspace"
	end
	local switched = false
	if cur.id ~= src_session then
		cx.sessions:switch(src_session)
		switched = true
	end
	local function restore_session()
		local back_to = if cur.id == src_session then session_id else cur.id
		pcall(function() cx.sessions:switch(back_to) end)
	end

	local l = cx.session:layout(tab_id)
	if not l or not l.root then
		if switched then restore_session() end
		return false, "tab layout unavailable"
	end
	local panes: { number } = {}
	local function collect(t: TabTree?)
		if not t then return end
		if t.pane and not model.is_mine(cx, t.pane) then
			table.insert(panes, t.pane)
		end
		collect(t[1])
		collect(t[2])
	end
	collect(l.root)
	if #panes == 0 then
		if switched then restore_session() end
		return false, "nothing to move"
	end

	local src_name: string? = nil
	local src_color: string? = nil
	for _, t in cx.session:tabs() do
		if t.id == tab_id then
			src_name = t.name
			src_color = t.color or tern.kv.get("tab_color_" .. tab_id)
			break
		end
	end
	local first = table.remove(panes, 1)
	local ok_move, new_tab, move_err = pcall(function()
		return cx.layout:move_to_new_tab(first, session_id, { focus = false })
	end)
	if not ok_move or not new_tab then
		tern.log.warn("workspaces-sidebar: move_to_new_tab failed", tostring(move_err or new_tab))
		if switched then restore_session() end
		return false, tostring(move_err or new_tab or "move failed")
	end
	-- Carry the tab's custom name and color to its new id.
	if src_name and src_name ~= "" then
		pcall(function() cx.layout:name_tab(new_tab, src_name) end)
	end
	if src_color then
		pcall(function() cx.layout:color_tab(new_tab, src_color) end)
		tern.kv.set("tab_color_" .. new_tab, src_color)
	end

	for _, p in panes do
		local ok_fold, folded, fold_err = pcall(function()
			return cx.layout:move_to_tab(p, new_tab, { focus = false })
		end)
		if not ok_fold or not folded then
			-- Fallback: give the block a tab of its own in the target session instead of
			-- letting the cleanup below close it.
			local ok_alone, alt_tab, alt_err = pcall(function()
				return cx.layout:move_to_new_tab(p, session_id, { focus = false })
			end)
			tern.log.warn(
				"workspaces-sidebar: move_to_tab failed",
				tostring(fold_err or folded),
				"fallback=" .. tostring(ok_alone and alt_tab ~= nil) .. " " .. tostring(alt_err)
			)
		end
	end

	-- Close the leftover source tab only when nothing but our rail(s) remain in it.
	model.invalidate()
	local after = cx.session:layout(tab_id)
	local foreign_left = false
	if after and after.root then
		local function scan(t: TabTree?)
			if not t then return end
			if t.pane and not model.is_mine(cx, t.pane) then
				foreign_left = true
			end
			scan(t[1])
			scan(t[2])
		end
		scan(after.root)
		if not foreign_left then
			pcall(function()
				layout_mod.close_tab(cx, tab_id)
			end)
		end
	end

	if foreign_left then
		-- Keep the user on the session they were viewing (the source, when it was current)
		-- so the block that stayed behind stays visible.
		pcall(function()
			cx.sessions:switch(cur.id)
		end)
		return false, "some blocks stayed behind"
	end
	restore_session()
	return true, nil, new_tab
end
local function pick_move_target(cx: WindowCx, tab_id: number)
	local cur_id = cx.sessions:current().id
	local items: { PickItem } = {}
	for _, s in cx.sessions:list() do
		if s.id ~= cur_id then
			local ntabs = s.tabs
			table.insert(items, {
				label = s.name,
				detail = ntabs .. (if ntabs == 1 then " tab" else " tabs"),
				icon = "sidebar",
				session = s.id,
			})
		end
	end
	if #items == 0 then
		cx:toast("info", "No other workspace to move to")
		return
	end
	cx:pick({
		items = items,
		placeholder = "Move tab to workspace",
		icon = "sidebar",
		action = "move",
	}):next(function(item: PickItem?, err: string?, ncx: WindowCx?)
		if not ncx then
			if err then
				tern.log.warn("move pick failed:", err)
			end
			return
		end
		if err then
			ncx:toast("error", "Move failed", err)
			return
		end
		if not item then return end
		model.invalidate()
		local moved, mferr = move_tab_to_session(ncx, tab_id, item.session :: number)
		if not moved and mferr then
			ncx:toast("error", "Move failed", mferr)
		end
		last_fp = nil
		pcall(refresh, ncx)
	end)
end

local function step(cx: WindowCx, d: number)
	local list = cx.sessions:list()
	for i, s in list do
		if s.current then
			cx.sessions:switch(list[(i - 1 + d) % #list + 1].id)
			return
		end
	end
end

-- Attention jump across all sessions. Rotates past the tab you are already on, so pressing
-- the binding again moves to the next tab that needs you instead of re-landing on this one.
local function find_attention_tab(cx: WindowCx): (number?, number?)
	local agent_map: { [number]: string } = {}
	local ok_ag, agents = pcall(function() return cx.agents:list() end)
	if ok_ag and agents then
		for _, a in agents do
			if a.pane and a.state == "waiting_input" then
				agent_map[a.pane] = a.state
			end
		end
	end

	local tabs = cx.session:tabs()
	local n = #tabs
	if n == 0 then
		return nil, nil
	end
	local focused = cx.session:focused()
	local cur_tab = if focused then cx.session:tab_of(focused) else nil
	local start = 1
	for i, t in tabs do
		if t.id == cur_tab then
			start = i % n + 1
			break
		end
	end

	local function scan_tab(t: TabInfo, skip_pane: number?): number?
		local l = cx.session:layout(t.id)
		if not l or not l.root then
			return nil
		end
		local function scan(tree: any): number?
			if not tree then return nil end
			if tree.pane and tree.pane ~= skip_pane then
				local pinfo = cx.session:pane(tree.pane)
				if pinfo and not model.is_mine(cx, tree.pane) then
					local ag_state = agent_map[tree.pane]
					if ag_state == "waiting_input" or pinfo.alert or (pinfo.last and pinfo.last.status ~= 0) then
						return tree.pane
					end
				end
			end
			return scan(tree[1]) or scan(tree[2])
		end
		return scan(l.root)
	end

	-- First pass skips the pane you are focused on; the second admits it, so the command
	-- never claims "all clear" while the block in front of you is the one asking.
	for pass = 1, 2 do
		local skip = if pass == 1 then focused else nil
		for k = 0, n - 1 do
			local t = tabs[(start - 1 + k) % n + 1]
			local target = scan_tab(t, skip)
			if target then
				return t.id, target
			end
		end
	end
	return nil, nil
end

tern.command({
	id = "toggle",
	title = "Workspaces: toggle sidebar",
	icon = "sidebar",
	keys = { "cmd+alt+shift+b" },
	run = function(cx)
		if tern.kv.get("pinned") ~= false then
			tern.kv.set("pinned", false)
			if mounted then
				pcall(tern.ui.unmount, MOUNT_ID)
				mounted = false
			end
			last_fp = nil
			model.invalidate()
		else
			tern.kv.set("pinned", true)
			last_fp = nil
			mount_fail_count = 0
			mount_healthy_ticks = 0
			model.invalidate()
			ensure_pinned(cx)
		end
	end,
})
tern.command({ id = "new", title = "Workspaces: new", icon = "plus", run = function(cx)
	local cwd, name = current_context(cx)
	cx.sessions:create({ name = name, cwd = cwd })
	last_fp = nil
	pcall(ensure_pinned, cx)
end })
tern.command({
	id = "toggle_path_style",
	title = "Workspaces: toggle path style (smart / fish)",
	icon = "pen",
	run = function(cx)
		local cur = tern.kv.get("path_style") or "smart"
		local next_style = if cur == "smart" then "fish" else "smart"
		tern.kv.set("path_style", next_style)
		cx:toast("info", "Path style: " .. next_style)
		last_fp = nil
		refresh(cx)
	end,
})
tern.command({
	id = "cycle_tab_color",
	title = "Workspaces: cycle active tab color",
	icon = "palette",
	keys = { "cmd+alt+shift+c" },
	run = function(cx)
		local focused = cx.session:focused()
		local tab_id = if focused then cx.session:tab_of(focused) else nil
		if tab_id then
			local cur_color: TabColor? = nil
			for _, t in cx.session:tabs() do
				if t.id == tab_id then
					cur_color = t.color or tern.kv.get("tab_color_" .. t.id)
					break
				end
			end
			local next_c = next_tab_color(cur_color)
			-- Tern 0.9.40 raises on an unknown tab; it may close between the draw and the action.
			local ok = pcall(function()
				cx.layout:color_tab(tab_id, next_c)
			end)
			if ok then
				tern.kv.set("tab_color_" .. tab_id, next_c)
				cx:toast("info", "Tab color: " .. (next_c or "none"))
			end
			last_fp = nil
			refresh(cx)
		end
	end,
})
tern.command({
	id = "toggle_color_tags",
	title = "Workspaces: toggle color tags",
	icon = "palette",
	run = function(cx)
		local cur = tern.kv.get("color_tags_enabled")
		local next_val = if cur == false then true else false
		tern.kv.set("color_tags_enabled", next_val)
		cx:toast("info", "Color tags: " .. (if next_val then "ON" else "OFF"))
		if not next_val then
			for _, t in cx.session:tabs() do
				pcall(function()
					cx.layout:color_tab(t.id, nil)
				end)
			end
		else
			for _, t in cx.session:tabs() do
				local saved = tern.kv.get("tab_color_" .. t.id)
				if saved then
					pcall(function()
						cx.layout:color_tab(t.id, saved)
					end)
				end
			end
		end
		last_fp = nil
		refresh(cx)
	end,
})
tern.command({
	id = "toggle_color_labels",
	title = "Workspaces: toggle color tag labels",
	icon = "pen",
	run = function(cx)
		local cur = tern.kv.get("color_labels_enabled")
		local next_val = not (cur == true)
		tern.kv.set("color_labels_enabled", next_val)
		cx:toast("info", "Color tag labels: " .. (if next_val then "ON" else "OFF"))
		last_fp = nil
		refresh(cx)
	end,
})
tern.command({
	id = "toggle_action_buttons",
	title = "Workspaces: toggle action buttons",
	icon = "sidebar",
	run = function(cx)
		local cur = tern.kv.get("action_buttons_enabled")
		if cur == nil then
			cur = true
		end
		local next_val = not cur
		tern.kv.set("action_buttons_enabled", next_val)
		cx:toast("info", "Action buttons: " .. (if next_val then "ON" else "OFF"))
		last_fp = nil
		refresh(cx)
	end,
})
tern.command({ id = "next", title = "Workspaces: next", keys = { "cmd+alt+shift+]" }, run = function(cx) step(cx, 1) end })
tern.command({ id = "prev", title = "Workspaces: previous", keys = { "cmd+alt+shift+[" }, run = function(cx) step(cx, -1) end })

-- Direct workspace jumps Cmd+Alt+1..9 (avoid terminal ctrl+alt preset conflicts)
for i = 1, 9 do
	tern.command({
		id = "goto_ws_" .. i,
		title = "Workspaces: go to " .. i,
		run = function(cx)
			local list = cx.sessions:list()
			if #list >= i then
				cx.sessions:switch(list[i].id)
				last_fp = nil
				refresh(cx)
			end
		end,
	})
end

-- Bind the chords through tern.bind at load (runs once per plugin VM start)
for i = 1, 9 do
	tern.bind("cmd+alt+" .. i, "plugin.workspaces-sidebar.goto_ws_" .. i)
end



-- Attention jump command
tern.command({
	id = "attention",
	title = "Workspaces: next needing attention",
	icon = "bell",
	keys = { "cmd+alt+shift+a" },
	run = function(cx)
		local tab_id, pane = find_attention_tab(cx)
		if tab_id and pane then
			local target_tab: TabInfo? = nil
			for _, t in cx.session:tabs() do
				if t.id == tab_id then
					target_tab = t
					break
				end
			end
			if target_tab then
				local cur_s = cx.sessions:current().id
				if target_tab.session ~= cur_s then
					cx.sessions:switch(target_tab.session)
				end
				cx.layout:focus(pane)
				cx:toast("info", "Jumped to tab needing attention")
			end
		else
			cx:toast("info", "All tasks clear")
		end
	end,
})

-- Native chrome status line segment (pure formatter, zero allocation in callback)
local cached_status_segments: { StatusSegment }? = nil
local cached_status_name: string? = nil

local function set_status_name(name: string)
	if cached_status_name == name then
		return
	end
	cached_status_name = name
	cached_status_segments = {
		{
			text = " ▸ " .. name,
			icon = "sidebar",
			tone = "accent",
			command = "plugin.workspaces-sidebar.toggle",
		},
	}
	tern.chrome.refresh()
end

local function rename_workspace(cx: WindowCx, session_id: number)
	local current_name = ""
	for _, s in cx.sessions:list() do
		if s.id == session_id then
			current_name = s.name
			break
		end
	end
	cx:prompt({
		value = current_name,
		placeholder = "Workspace name",
		icon = "pencil",
		action = "rename",
	}):next(function(text: string?, err: string?, ncx: WindowCx?)
		if not ncx then
			if err then
				tern.log.warn("rename prompt failed:", err)
			end
			return
		end
		if err then
			ncx:toast("error", "Rename failed", err)
			return
		end
		if text == nil then
			return
		end
		local name = string.match(text, "^%s*(.-)%s*$") or ""
		if name == "" or name == current_name then
			return
		end
		local ok, rerr = pcall(function()
			ncx.sessions:rename(session_id, name)
		end)
		if not ok then
			ncx:toast("error", "Rename failed", tostring(rerr))
			return
		end
		if ncx.sessions:current().id == session_id then
			set_status_name(name)
		end
		model.invalidate()
		last_fp = nil
		pcall(refresh, ncx)
	end)
end

local function rename_tab(cx: WindowCx, tab_id: number)
	local cur_name: string? = nil
	for _, t in cx.session:tabs() do
		if t.id == tab_id then
			cur_name = t.name
			break
		end
	end
	cx:prompt({
		value = cur_name or "",
		placeholder = "Tab name (empty restores default)",
		action = "rename",
	}):next(function(name: string?, err: string?, ncx: WindowCx?)
		if not ncx then
			return false
		end
		if err or name == nil then
			return false
		end
		local trimmed = string.match(name, "^%s*(.-)%s*$") or name
		local ok = pcall(function()
			ncx.layout:name_tab(tab_id, if trimmed == "" then nil else trimmed)
		end)
		if ok then
			last_fp = nil
			pcall(refresh, ncx)
		else
			ncx:toast("error", "Rename failed")
		end
		return true
	end)
end

local function session_tabs_sorted(cx: WindowCx, session_id: number): { TabInfo }
	local list: { TabInfo } = {}
	for _, t in cx.session:tabs() do
		if t.session == session_id then
			table.insert(list, t)
		end
	end
	table.sort(list, function(a: TabInfo, b: TabInfo) return a.position < b.position end)
	return list
end

-- One-based session position to insert before `before_id`, ignoring `exclude_id`.
local function position_before(cx: WindowCx, session_id: number, before_id: number, exclude_id: number): number
	local list = session_tabs_sorted(cx, session_id)
	local pos = 0
	for _, t in list do
		if t.id ~= exclude_id then
			if before_id ~= 0 and t.id == before_id then
				return pos + 1
			end
			pos += 1
		end
	end
	return pos + 1
end

handle_action = function(cx: WindowCx, act: string): boolean?
	local kind, rest = string.match(act, "^([%a_]+):?(.*)$")
	if not kind then
		return nil
	end
	local nums: { number } = {}
	for n in string.gmatch(rest or "", "%d+") do
		table.insert(nums, tonumber(n) :: number)
	end
	local function finish()
		model.invalidate()
		last_fp = nil
		pcall(refresh, cx)
	end

	if kind == "cancel_move" then
		if tern.kv.get("moving_tab") ~= nil then
			tern.kv.set("moving_tab", nil)
			cx:toast("info", "Move cancelled")
			finish()
		end
		return true
	elseif kind == "new_ws" then
		local cwd, name = current_context(cx)
		cx.sessions:create({ name = name, cwd = cwd })
		finish()
		return true
	elseif kind == "switch_ws" and nums[1] then
		cx.sessions:switch(nums[1])
		finish()
		return true
	elseif kind == "switch_tab" and nums[1] then
		local tab_id = nums[1]
		local target_tab: TabInfo? = nil
		for _, t in cx.session:tabs() do
			if t.id == tab_id then
				target_tab = t
				break
			end
		end
		if target_tab then
			local cur_s = cx.sessions:current().id
			if target_tab.session ~= cur_s then
				cx.sessions:switch(target_tab.session)
			end
			local dest = layout_mod.find_tab_terminal(cx, model.is_mine, tab_id) or target_tab.pane
			if dest then
				cx.layout:focus(dest)
			end
			finish()
		end
		return true
	elseif kind == "fold" and nums[1] then
		local sid = nums[1]
		local cur_s = cx.sessions:current().id
		local is_curr = (sid == cur_s)
		local cur_collapsed = model.is_session_collapsed(sid, is_curr)
		tern.kv.set("fold_" .. sid, not cur_collapsed)
		finish()
		return true
	elseif kind == "new_tab" and nums[1] then
		local sid = nums[1]
		local cur_s = cx.sessions:current().id
		if sid ~= cur_s then
			cx.sessions:switch(sid)
		end
		local cwd = get_session_cwd(cx, sid)
		cx.layout:new_tab({ cwd = cwd }, { focus = true })
		finish()
		return true
	elseif kind == "close_ws" and nums[1] then
		local sid = nums[1]
		for _, s in cx.sessions:list() do
			if s.id == sid and not s.locked then
				cx.sessions:close(sid)
				break
			end
		end
		finish()
		return true
	elseif kind == "rename_ws" and nums[1] then
		rename_workspace(cx, nums[1])
		return true
	elseif kind == "lock_ws" and nums[1] then
		local sid = nums[1]
		for _, s in cx.sessions:list() do
			if s.id == sid then
				if s.locked then
					cx.sessions:unlock(sid)
					cx:toast("info", s.name .. " unlocked")
				else
					cx.sessions:lock(sid)
					cx:toast("info", s.name .. " locked")
				end
				break
			end
		end
		finish()
		return true
	elseif kind == "close_tab" and nums[1] then
		local tab_id = nums[1]
		local tabs = cx.session:tabs()
		local target_session: number? = nil
		for _, t in tabs do
			if t.id == tab_id then
				target_session = t.session
				break
			end
		end
		local count_in_session = 0
		if target_session then
			for _, t in tabs do
				if t.session == target_session then
					count_in_session += 1
				end
			end
		end
		if count_in_session > 1 then
			layout_mod.close_tab(cx, tab_id)
			finish()
		end
		return true
	elseif kind == "rename_tab" and nums[1] then
		rename_tab(cx, nums[1])
		return true
	elseif kind == "color_tab" and nums[1] then
		local tab_id = nums[1]
		local cur_c: TabColor? = nil
		for _, t in cx.session:tabs() do
			if t.id == tab_id then
				cur_c = t.color or tern.kv.get("tab_color_" .. tab_id)
				break
			end
		end
		local next_c = next_tab_color(cur_c)
		local ok = pcall(function()
			cx.layout:color_tab(tab_id, next_c)
		end)
		if ok then
			tern.kv.set("tab_color_" .. tab_id, next_c)
		end
		finish()
		return true
	elseif kind == "move_tab" and nums[1] then
		tern.kv.set("moving_tab", nums[1])
		cx:toast("info", "Pick a workspace to move this tab to")
		finish()
		return true
	elseif kind == "move_here" and nums[1] then
		local moving = tern.kv.get("moving_tab")
		if moving then
			local moved, mferr = move_tab_to_session(cx, moving, nums[1])
			tern.kv.set("moving_tab", nil)
			if not moved and mferr then
				cx:toast("error", "Move failed", mferr)
			end
			finish()
		end
		return true
	elseif kind == "order_tab" and nums[1] and nums[2] then
		local ok_order, order_err = pcall(function()
			cx.layout:order_tab(nums[1], nums[2])
		end)
		if not ok_order then
			tern.log.warn("workspaces-sidebar: order_tab failed", tostring(order_err))
		end
		finish()
		return true
	elseif kind == "drop_tab" and nums[1] and nums[2] then
		local tab_id, session_id = nums[1], nums[2]
		local before_id = nums[3] or 0
		local src: TabInfo? = nil
		for _, t in cx.session:tabs() do
			if t.id == tab_id then
				src = t
				break
			end
		end
		if src then
			if src.session == session_id then
				if before_id ~= tab_id then
					local target_pos = position_before(cx, session_id, before_id, tab_id)
					if target_pos ~= src.position then
						pcall(function()
							cx.layout:order_tab(tab_id, target_pos)
						end)
					end
				end
			else
				local moved, mferr, new_tab_id = move_tab_to_session(cx, tab_id, session_id)
				if not moved then
					if mferr then
						cx:toast("error", "Move failed", mferr)
					end
				elseif new_tab_id and before_id ~= new_tab_id then
					local target_pos = position_before(cx, session_id, before_id, new_tab_id)
					pcall(function()
						cx.layout:order_tab(new_tab_id, target_pos)
					end)
				end
			end
			finish()
		end
		return true
	elseif kind == "drop_ws" and nums[1] and nums[2] then
		local tab_id, session_id = nums[1], nums[2]
		local src_session: number? = nil
		for _, t in cx.session:tabs() do
			if t.id == tab_id then
				src_session = t.session
				break
			end
		end
		if src_session and src_session ~= session_id then
			local moved, mferr = move_tab_to_session(cx, tab_id, session_id)
			if not moved and mferr then
				cx:toast("error", "Move failed", mferr)
			end
			finish()
		end
		return true
	elseif kind == "unpark" and nums[1] then
		local ok_un, unparked, unpark_err = pcall(function()
			return cx.layout:unpark(nums[1])
		end)
		if not (ok_un and unparked) then
			cx:toast("error", "Unpark failed", tostring(unpark_err or unparked))
		end
		finish()
		return true
	end
	return nil
end

tern.command({
	id = "rename",
	title = "Workspaces: rename workspace",
	icon = "pencil",
	run = function(cx)
		rename_workspace(cx, cx.sessions:current().id)
	end,
})

tern.command({
	id = "move_tab",
	title = "Workspaces: move tab to workspace...",
	icon = "sidebar",
	run = function(cx)
		local focused = cx.session:focused()
		local tab_id = if focused then cx.session:tab_of(focused) else nil
		if tab_id then
			pick_move_target(cx, tab_id)
		end
	end,
})
local function shift_tab(cx: WindowCx, d: number)
	local focused = cx.session:focused()
	local tab_id = if focused then cx.session:tab_of(focused) else nil
	if not tab_id then
		return
	end
	for _, t in cx.session:tabs() do
		if t.id == tab_id then
			local pos = t.position + d
			if pos >= 1 then
				local ok = pcall(function()
					cx.layout:order_tab(tab_id, pos)
				end)
				if ok then
					model.invalidate()
					last_fp = nil
					refresh(cx)
				end
			end
			return
		end
	end
end
tern.command({
	id = "move_tab_up",
	title = "Workspaces: move active tab up",
	icon = "sidebar",
	run = function(cx)
		shift_tab(cx, -1)
	end,
})
tern.command({
	id = "move_tab_down",
	title = "Workspaces: move active tab down",
	icon = "sidebar",
	run = function(cx)
		shift_tab(cx, 1)
	end,
})

-- Rename the focused tab (missing when several agent tabs share one repo directory).
tern.command({
	id = "rename_tab",
	title = "Workspaces: rename active tab",
	icon = "pen",
	run = function(cx)
		local focused = cx.session:focused()
		local tab_id = if focused then cx.session:tab_of(focused) else nil
		if not tab_id then
			return
		end
		rename_tab(cx, tab_id)
	end,
})
-- Fuzzy switcher across every workspace and tab.
tern.command({
	id = "switch_any",
	title = "Workspaces: switch to tab...",
	icon = "sidebar",
	run = function(cx)
		local ok_s, sessions = pcall(function() return cx.sessions:list() end)
		if not ok_s or not sessions then
			return
		end
		local name_by_id: { [number]: string } = {}
		for _, s in sessions do
			name_by_id[s.id] = s.name
		end
		local focused = cx.session:focused()
		local cur_tab = if focused then cx.session:tab_of(focused) else nil
		local items: { PickItem } = {}
		for _, t in cx.session:tabs() do
			local group = name_by_id[t.session] or "Workspace"
			local detail_parts: { string } = {}
			if t.cwd and t.cwd ~= "" then
				table.insert(detail_parts, format.path(t.cwd))
			end
			if t.session == cx.sessions:current().id then
				table.insert(detail_parts, "current")
			end
			table.insert(items, {
				label = format.tab_display_name(t, cx),
				detail = table.concat(detail_parts, " · "),
				group = group,
				current = t.id == cur_tab,
				session = t.session,
				tab = t.id,
				pane = t.pane,
			})
		end
		if #items == 0 then
			return
		end
		cx:pick({ items = items, placeholder = "Switch to tab..." }):next(function(item: PickItem?, err: string?, ncx: WindowCx?)
			if not ncx or err or not item then
				return
			end
			local session_id = item.session :: number
			local tab_id = item.tab :: number
			local pane = item.pane :: number
			local cur_s = ncx.sessions:current().id
			if session_id ~= cur_s then
				ncx.sessions:switch(session_id)
			end
			local dest = layout_mod.find_tab_terminal(ncx, model.is_mine, tab_id) or pane
			if dest then
				ncx.layout:focus(dest)
			end
			last_fp = nil
			pcall(refresh, ncx)
		end)
	end,
})
-- Clear every alert in the current workspace without moving focus.
tern.command({
	id = "clear_alerts",
	title = "Workspaces: clear alerts",
	icon = "bell",
	run = function(cx)
		local cleared = 0
		for _, p in cx.session:panes() do
			if p.alert and not model.is_mine(cx, p.pane) then
				local ok = pcall(function() return cx.session:clear_alert(p.pane) end)
				if ok then
					cleared += 1
				end
			end
		end
		if cleared > 0 then
			cx:toast("info", "Cleared " .. cleared .. (if cleared == 1 then " alert" else " alerts"))
			last_fp = nil
			refresh(cx)
		end
	end,
})
tern.chrome.status(function(_pane: StatusPaneInfo): { StatusSegment }?
	return cached_status_segments
end)

-- Native widget bar (Tern 0.9.35): render is a pure formatter (4 ms, no cx), so the
-- snapshot and hover-card rows are built by the poll loop and read back here.
local WIDGET_ID = "workspaces"
local cached_widget: WidgetView? = nil
local widget_fp: string? = nil

local function clip(s: string, max: number): string
	if #s <= max then
		return s
	end
	return string.sub(s, 1, max)
end

local function session_tab_count(s: ManagedSession, fallback: number): number
	local raw: any = s.tabs
	if type(raw) == "number" then
		return raw
	elseif type(raw) == "table" then
		return #raw
	end
	return fallback
end

local function update_widget(cx: WindowCx)
	local ok_s, sessions = pcall(function()
		return cx.sessions:list()
	end)
	if not ok_s or not sessions then
		return
	end
	local ok_c, cur = pcall(function()
		return cx.sessions:current()
	end)
	local cur_id = if ok_c and cur then cur.id else nil

	-- Tabs of the shown session back up `ManagedSession.tabs` when it is absent.
	local ok_t, tabs = pcall(function()
		return cx.session:tabs()
	end)
	local live = 0
	if ok_t and tabs then
		for _, t in tabs do
			if cur_id == nil or t.session == cur_id then
				live += 1
			end
		end
	end

	local parts: { string } = {}
	local rows: { WidgetCardRow } = {}
	local current_name = if ok_c and cur then cur.name else ""
	local cur_tabs = 0
	local wait_by_session: { [number]: number } = {}
	local alert_by_session: { [number]: number } = {}
	do
		local ok_flags, flags = pcall(model.collect_tab_flags, cx)
		if ok_flags and flags and ok_t and tabs then
			for _, t in tabs do
				local f = flags[t.id]
				if f then
					if f.waiting then
						wait_by_session[t.session] = (wait_by_session[t.session] or 0) + 1
					end
					if f.alert then
						alert_by_session[t.session] = (alert_by_session[t.session] or 0) + 1
					end
				end
			end
		end
	end
	local attn_wait = 0
	for _, n in pairs(wait_by_session) do
		attn_wait += n
	end
	local attn_alert = 0
	for _, n in pairs(alert_by_session) do
		attn_alert += n
	end
	local attn_total = attn_wait + attn_alert
	local ok_h, hosts = pcall(function() return cx.hosts:list() end)
	local host_line = ""
	if ok_h and hosts and #hosts > 1 then
		local names: { string } = {}
		for _, h in hosts do
			table.insert(names, h.name .. (if h.state ~= "connected" then " (" .. h.state .. ")" else ""))
		end
		host_line = "Hosts: " .. clip(table.concat(names, ", "), 160)
		table.insert(rows, { id = "ws-hosts", heading = true, text = host_line })
	end
	-- Up to six workspaces fit a segmented tabs row; more fall back to the detail list.
	if #sessions > 1 and #sessions <= 6 then
		local btns: { WidgetCardButton } = {}
		for _, s in sessions do
			table.insert(btns, {
				id = "switch-" .. s.id,
				label = clip(s.name, 20),
				selected = s.current,
			})
		end
		table.insert(rows, {
			id = "ws-switch",
			heading = true,
			text = "Workspaces",
			tabs = true,
			actions = btns,
		})
	end
	local max_tabs = 1
	for _, s in sessions do
		local n = session_tab_count(s, 0)
		if n > max_tabs then
			max_tabs = n
		end
	end
	for _, s in sessions do
		local n = session_tab_count(s, if s.current then live else 0)
		table.insert(parts, s.id .. ":" .. (if s.current then "1" else "0") .. ":" .. (s.locked and "L" or "U") .. ":" .. s.name .. ":" .. n .. ":" .. (wait_by_session[s.id] or 0) .. ":" .. (alert_by_session[s.id] or 0))
		if s.current then
			if current_name == "" then
				current_name = s.name
			end
			cur_tabs = n
		end
		if #rows < 32 then
			local actions: { WidgetCardButton }? = nil
			if not s.current then
				actions = { { id = "switch", label = "Switch" } }
			end
			local row_text = clip(s.name, 160) .. " · " .. n .. (if n == 1 then " tab" else " tabs")
			local row_tone = if s.current then "accent" else "muted"
			local sw = wait_by_session[s.id] or 0
			local sa = alert_by_session[s.id] or 0
			if sw + sa > 0 then
				row_text ..= " · " .. (sw + sa) .. (if sa > 0 then "!" else "?")
				row_tone = if sa > 0 then "error" elseif sw > 0 then "warn" else row_tone
			end
			table.insert(rows, {
				id = "ws-" .. s.id,
				label = if s.current then "▸" else nil,
				text = row_text,
				tone = row_tone,
				actions = actions,
				meter = n / max_tabs,
			})
		end
	end

	local fp = table.concat(parts, "|") .. "|" .. host_line
	if fp == widget_fp then
		return
	end
	widget_fp = fp
	local pill = clip(current_name, 120) .. " (" .. cur_tabs .. ")"
	if attn_total > 0 then
		pill ..= " · " .. attn_total .. (if attn_alert > 0 then "!" else "?")
	end
	cached_widget = {
		text = pill,
		icon = "sidebar",
		tone = if attn_alert > 0 then "error" elseif attn_wait > 0 then "warn" else "accent",
		title = "Workspace " .. clip(current_name, 120) .. " · " .. cur_tabs .. (if cur_tabs == 1 then " tab" else " tabs"),
		command = "plugin.workspaces-sidebar.toggle",
		card = rows,
	}
	pcall(tern.chrome.refresh)
end

tern.chrome.widget(WIDGET_ID, {
	name = "Workspaces",
	description = "Current workspace & tab count",
	icon = "sidebar",
	styles = { "text" },
	render = function(_pane: StatusPaneInfo?): WidgetView?
		return cached_widget
	end,
})

-- Hover-card buttons: each row id carries its session so the click switches workspace.
tern.on("widget_action", function(ev: WidgetActionEvent, cx: WindowCx): boolean?
	if ev.widget ~= WIDGET_ID then
		return nil
	end
	-- A click on a segmented tabs button carries its workspace in `act`; detail-row
	-- actions carry it in `row`.
	local picked = tonumber(string.match(ev.act or "", "^switch%-(%d+)$"))
	local id = picked
	if not id then
		local row = string.match(ev.row, "^ws%-(%d+)$")
		id = row and tonumber(row)
	end
	if not id then
		return nil
	end
	local target: ManagedSession? = nil
	for _, s in cx.sessions:list() do
		if s.id == id then
			target = s
			break
		end
	end
	if not target then
		return nil
	end

	if picked or ev.act == "switch" or ev.act == "open" then
		cx.sessions:switch(id)
		last_fp = nil
		model.invalidate()
		pcall(ensure_pinned, cx)
		pcall(update_widget, cx)
		cx:toast("info", "Workspace: " .. target.name)
		return true
	elseif ev.act == "toggle" then
		if tern.kv.get("pinned") ~= false then
			tern.kv.set("pinned", false)
			if mounted then
				pcall(tern.ui.unmount, MOUNT_ID)
				mounted = false
			end
		else
			tern.kv.set("pinned", true)
		end
		last_fp = nil
		model.invalidate()
		pcall(ensure_pinned, cx)
		pcall(update_widget, cx)
		return true
	end
	return nil
end)

-- Background OS notifications: post once when a pane starts waiting or alerts (cx:notify is a
-- no-op while Tern is active), clear the notification when the state ends.
local attn_notified: { [number]: string } = {}
local attn_seeded = false
local function check_notifications(cx: WindowCx)
	local cur_state: { [number]: string } = {}
	local ok_ag, agents = pcall(function() return cx.agents:list() end)
	if ok_ag and agents then
		for _, a in agents do
			if a.pane and a.state == "waiting_input" and not model.is_mine(cx, a.pane) then
				cur_state[a.pane] = "waiting"
			end
		end
	end
	local ok_p, panes = pcall(function() return cx.session:panes() end)
	if ok_p and panes then
		for _, p in panes do
			local failed = p.last and p.last.status and p.last.status ~= 0
			if (p.alert or failed) and not model.is_mine(cx, p.pane) and cur_state[p.pane] ~= "waiting" then
				cur_state[p.pane] = "alert"
			end
		end
	end
	if not attn_seeded then
		attn_seeded = true
		for pane, st in cur_state do
			attn_notified[pane] = st
		end
		return
	end
	for pane, st in cur_state do
		if attn_notified[pane] ~= st then
			attn_notified[pane] = st
			local pinfo = cx.session:pane(pane)
			local label = if pinfo and pinfo.title and pinfo.title ~= "" then pinfo.title else ("pane " .. pane)
			local ok_n = pcall(function()
				return cx:notify({
					id = "ws-attn-" .. pane,
					title = if st == "alert" then "Needs attention: " .. label else "Waiting for input: " .. label,
					body = if st == "alert" then "A command failed or raised an alert." else "An agent is waiting for your input.",
					pane = pane,
				})
			end)
			if not ok_n then
				attn_notified[pane] = nil
			end
		end
	end
	local gone: { number } = {}
	for pane in attn_notified do
		if not cur_state[pane] then
			table.insert(gone, pane)
		end
	end
	for _, pane in gone do
		attn_notified[pane] = nil
		pcall(function() cx:remove_notification("ws-attn-" .. pane) end)
	end
end

-- Clicking a workspace notification: switch to its session and focus the block.
tern.on("notification_action", function(ev: NotificationActionEvent, cx: WindowCx)
	if ev.id and string.sub(ev.id, 1, 8) == "ws-attn-" then
		pcall(function() cx:remove_notification(ev.id) end)
	end
	local pane = ev.pane
	if not pane then
		return
	end
	-- Tern already switched tab/session and brought the window forward on ev.pane; just
	-- focus it and refresh. Never probe other sessions (that flash every workspace).
	local ok_p, pinfo = pcall(function() return cx.session:pane(pane) end)
	if ok_p and pinfo then
		pcall(function() cx.layout:focus(pane) end)
		last_fp = nil
		refresh(cx)
	end
end)

-- Single cache lifetime per poll cycle; caches invalidated on any mutation
local function poll(cx: WindowCx?)
	tern.timer(250, poll)
	if cx then
		model.invalidate()
		pcall(ensure_pinned, cx)

		-- Update the chrome snapshot for the pure status formatter
		local ok, cur = pcall(function() return cx.sessions:current() end)
		if ok and cur then
			set_status_name(cur.name)
		end

		pcall(update_widget, cx)
		pcall(check_notifications, cx)
	end
end

tern.timer(100, poll)
tern.on("cwd", function(_ev: CwdEvent, _cx: WindowCx)
	schedule_refresh()
end)

tern.on("title", function(_ev: TitleEvent, _cx: WindowCx)
	schedule_refresh()
end)

tern.on("command_started", function(_ev: CommandStartedEvent, _cx: WindowCx)
	schedule_refresh()
end)

tern.on("command_finished", function(_ev: CommandFinishedEvent, _cx: WindowCx)
	schedule_refresh()
end)

tern.on("agent_state", function(_ev: AgentStateEvent, _cx: WindowCx)
	schedule_refresh()
end)

tern.on("agent_finished", function(_ev: AgentFinishedEvent, _cx: WindowCx)
	schedule_refresh()
end)

tern.on("budget", function(ev: BudgetEvent, _cx: WindowCx)
	if ev.state == "paused" then
		tern.log.warn("workspaces-sidebar hook paused:", ev.hook, "budget ms:", ev.ms, "paused ms:", ev.paused_ms)
	else
		tern.log.info("workspaces-sidebar hook resumed:", ev.hook)
	end
end)

tern.on("window_start", function(cx: WindowCx)
	last_fp = nil
	model.invalidate()
	pcall(ensure_pinned, cx)
	pcall(update_widget, cx)
end)

tern.on("pane_closed", function(_ev: PaneLifecycleEvent, cx: WindowCx)
	last_fp = nil
	model.invalidate()
	pcall(refresh, cx)
end)

tern.on("tab_created", function(_ev: TabEvent, cx: WindowCx)
	last_fp = nil
	model.invalidate()
	pcall(ensure_pinned, cx)
end)

tern.on("tab_closed", function(ev: TabEvent, cx: WindowCx)
	-- Drop per-tab state so closed ids stop accumulating in kv and these tables.
	tern.kv.set("tab_color_" .. ev.tab, nil)
	last_fp = nil
	model.invalidate()
	pcall(ensure_pinned, cx)
end)

tern.on("focus", function(_ev: any, _cx: WindowCx)
	schedule_refresh()
end)

-- A session went away (closed here/elsewhere, `tern kill session`, end-on-success block).
-- Drop its fold state and repaint now instead of waiting for the next poll.
tern.on("session_ended", function(ev: SessionEndedEvent, cx: WindowCx)
	tern.kv.set("fold_" .. ev.session, nil)
	last_fp = nil
	model.invalidate()
	if ev.shown then
		-- This window already shows a surviving session; refresh the status segment.
		local ok, cur = pcall(function() return cx.sessions:current() end)
		if ok and cur then
			set_status_name(cur.name)
		end
	end
	schedule_refresh()
end)
