--!strict
-- Pinned Workspaces Sidebar for Tern — wiring only.
-- Logic lives in format.luau / model.luau / layout.luau / view.luau.
-- In Tern, canvas panes belong to a tab split tree; this plugin mounts the sidebar
-- canvas on the left of the active tab, syncs widths across tabs, and lists
-- sessions (= workspaces) with their tabs, badges and controls.

local format = require("./format")
local model = require("./model")
local layout_mod = require("./layout")
local view_mod = require("./view")

local TITLE = "Workspaces"
local HOME = tern.getenv("HOME") or ""
local opening = false
local last_fp: string?
local pane_fp: { [number]: string } = {}
local last_view: Node? = nil
local tab_opening_times: { [number]: number } = {}
-- True while this plugin moves dividers itself; ratio writes are then ignored, not user intent.
local syncing_ratios = false


local function mine(cx: WindowCx): { number }
	return model.mine(cx)
end

local refresh_scheduled = false

local function refresh(cx: WindowCx)
	local panes = mine(cx)
	if #panes == 0 then
		return
	end
	local fp = view_mod.fingerprint(cx)
	local focused = cx.session:focused()
	local active_tab = if focused then cx.session:tab_of(focused) else nil
	local active_pane: number? = nil
	if active_tab then
		for _, p in panes do
			if cx.session:tab_of(p) == active_tab then
				active_pane = p
				break
			end
		end
	end

	-- If global fingerprint changed, generate new view tree once
	if fp ~= last_fp or not last_view then
		last_fp = fp
		local ok, v = pcall(view_mod.build, cx)
		if ok and v then
			last_view = v
		end
	end

	if not last_view then
		return
	end

	-- Update active pane immediately if stale
	if active_pane and pane_fp[active_pane] ~= fp then
		-- A pane can close between `mine` and here; a raise would abandon the rest of the pass.
		local ok = pcall(function()
			cx.canvas:set(active_pane, { view = last_view })
		end)
		if ok then
			pane_fp[active_pane] = fp
		else
			pane_fp[active_pane] = nil
		end
	end

	-- Update at most 2 stale background panes per cycle to stay well under budget
	local bg_updated = 0
	for _, p in panes do
		if p ~= active_pane and pane_fp[p] ~= fp then
			local ok = pcall(function()
				cx.canvas:set(p, { view = last_view })
			end)
			pane_fp[p] = if ok then fp else nil
			bg_updated += 1
			if bg_updated >= 2 then
				break
			end
		end
	end
end

local ensure_pinned: (cx: WindowCx) -> ()

-- Sizes a tab's sidebar without letting the echo of our own divider moves register as a drag.
local function snap_to_target(cx: WindowCx, pane: number, tab_id: number, target: number)
	local was_syncing = syncing_ratios
	syncing_ratios = true
	layout_mod.match_ratio(cx, model.is_mine, pane, tab_id, target)
	syncing_ratios = was_syncing
end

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
			pcall(refresh, cx)
		end
	end)
end


local function open(cx: WindowCx, tab_id: number, focus: boolean)
	if opening then
		return
	end
	local now = tern.now()
	local last_time = tab_opening_times[tab_id]
	if last_time and (now - last_time) < 1200 then
		return
	end
	tab_opening_times[tab_id] = now

	opening = true
	pcall(function()
		local focused = cx.session:focused()
		local active_tab = if focused then cx.session:tab_of(focused) else nil
		-- Split target: the tab's own terminal; else the focused pane when this is the active tab.
		local split_target = layout_mod.find_tab_terminal(cx, model.is_mine, tab_id)
			or (if active_tab == tab_id then focused else nil)
		local dir: Dir? = if split_target then "left" else nil
		local want = layout_mod.target_ratio()
		-- Native placement (0.9.8): opens left of target at the saved width, no move/resize hops.
		local pane, _err = cx.canvas:open({
			title = TITLE,
			about = "Workspaces Sidebar. Click workspace to switch, tab to focus, ✎ to rename, ✕ to close.",
			view = view_mod.build(cx),
			how = "beside",
			focus = focus,
			target = split_target,
			dir = dir,
			ratio = if split_target then want else nil,
		})
		if not pane then
			return
		end
		model.invalidate()

		local l = cx.session:layout(tab_id)
		local root = if l then l.root else nil
		local placed = split_target ~= nil and root ~= nil and layout_mod.is_in_left_rail(root, pane)
		if placed and root then
			-- Record the opened ratio so focus/ensure_pinned don't read it as a user drag;
			-- snap only if Tern clamped it away from the saved width.
			local cur = root.ratio
			if cur then
				layout_mod.set_known_ratio(tab_id, cur)
				if math.abs(cur - want) > 0.015 then
					snap_to_target(cx, pane, tab_id, want)
				end
			end
		elseif split_target and active_tab == tab_id then
			cx.layout:move(pane, split_target, "left", { focus = false })
			snap_to_target(cx, pane, tab_id, want)
		elseif cx.session:tab_of(pane) ~= tab_id then
			cx.layout:move_to_tab(pane, tab_id, { focus = false })
		end
	end)
	opening = false
end

-- Ensures active tab in shown workspace has the sidebar mounted and synced
-- `pinned` is unset on a fresh install; only an explicit `false` hides the rail.
function ensure_pinned(cx: WindowCx)
	if tern.kv.get("pinned") == false then
		return
	end
	model.restore_tab_colors(cx)
	local cur_session = cx.sessions:current().id
	local tr = layout_mod.target_ratio()
	local focused = cx.session:focused()
	local active_tab = if focused then cx.session:tab_of(focused) else nil

	-- Fallback if focused is nil: pick first tab in current session and focus its terminal
	if not active_tab then
		for _, t in cx.session:tabs() do
			if t.session == cur_session then
				active_tab = t.id
				local term = layout_mod.find_tab_terminal(cx, model.is_mine, t.id)
				if term then
					cx.layout:focus(term)
				end
				break
			end
		end
	end

	if active_tab then
		local has, pane = model.tab_has_sidebar(cx, active_tab)
		if not has then
			open(cx, active_tab, false)
		elseif pane then
			local l = cx.session:layout(active_tab)
			if l and l.root and l.root.ratio then
				-- Reposition sidebar to left if not already in the left rail
				if not layout_mod.is_in_left_rail(l.root, pane) then
					local target = layout_mod.find_tab_terminal(cx, model.is_mine, active_tab)
					if target then
						cx.layout:move(pane, target, "left", { focus = false })
						model.invalidate()
						-- The move rebuilds the split tree: read the fresh ratio, not the old one.
						l = cx.session:layout(active_tab) or l
					end
				end
				local cur_r = l.root.ratio
				local prev_known = layout_mod.known_ratio(active_tab)
				if prev_known and math.abs(cur_r - prev_known) > 0.015 then
					-- Manual divider drag detection: a ratio change since the last focus.
					local recorded = layout_mod.record_ratio(cur_r)
					if recorded then
						tr = recorded
					end
				end
				layout_mod.set_known_ratio(active_tab, cur_r)
				if math.abs(cur_r - tr) > 0.015 then
					snap_to_target(cx, pane, active_tab, tr)
				end
			end
		end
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
local function move_tab_to_session(cx: WindowCx, tab_id: number, session_id: number): (boolean, string?)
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

	local first = table.remove(panes, 1)
	local ok_move, new_tab, move_err = pcall(function()
		return cx.layout:move_to_new_tab(first, session_id, { focus = false })
	end)
	if not ok_move or not new_tab then
		tern.log.warn("workspaces-sidebar: move_to_new_tab failed", tostring(move_err or new_tab))
		if switched then restore_session() end
		return false, tostring(move_err or new_tab or "move failed")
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
	return true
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
		local panes = mine(cx)
		if tern.kv.get("pinned") ~= false or #panes > 0 then
			tern.kv.set("pinned", false)
			for _, p in panes do
				pcall(function()
					cx.layout:close(p)
				end)
			end
			model.invalidate()
		else
			tern.kv.set("pinned", true)
			opening = false
			last_fp = nil
			ensure_pinned(cx)
			refresh(cx)
		end
	end,
})
tern.command({ id = "new", title = "Workspaces: new", icon = "plus", run = function(cx)
	local cwd, name = current_context(cx)
	cx.sessions:create({ name = name, cwd = cwd })
	last_fp = nil
	pcall(ensure_pinned, cx)
	pcall(refresh, cx)
end })
tern.command({
	id = "toggle_path_style",
	title = "Workspaces: toggle path style (smart / fish)",
	icon = "text",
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
			local next_c = view_mod.next_tab_color(cur_color)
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
	icon = "text",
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
	id = "toggle_auto_close_empty",
	title = "Workspaces: toggle auto-close empty tabs",
	icon = "x",
	run = function(cx)
		local cur = tern.kv.get("auto_close_empty_tabs")
		if cur == nil then
			cur = true
		end
		local next_val = not cur
		tern.kv.set("auto_close_empty_tabs", next_val)
		cx:toast("info", "Auto-close empty tabs: " .. (if next_val then "ON" else "OFF"))
		if next_val then
			model.auto_close_empty_tabs(cx)
		end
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

-- Esc cancels move mode (guarded: only acts when moving_tab is set)
tern.bind("esc", function(cx: WindowCx)
	if tern.kv.get("moving_tab") then
		tern.kv.set("moving_tab", nil)
		cx:toast("info", "Move cancelled")
		last_fp = nil
		refresh(cx)
	end
end)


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
	icon = "text",
	run = function(cx)
		local focused = cx.session:focused()
		local tab_id = if focused then cx.session:tab_of(focused) else nil
		if not tab_id then
			return
		end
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
	icon = "alert",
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
	local attn_wait, attn_alert = 0, 0
	do
		local ok_ag, agents = pcall(function() return cx.agents:list() end)
		if ok_ag and agents then
			for _, a in agents do
				if a.state == "waiting_input" then
					attn_wait += 1
				end
			end
		end
		local ok_p, panes = pcall(function() return cx.session:panes() end)
		if ok_p and panes then
			for _, p in panes do
				if p.alert and not model.is_mine(cx, p.pane) then
					attn_alert += 1
				end
			end
		end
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
		table.insert(parts, s.id .. ":" .. (if s.current then "1" else "0") .. ":" .. (s.locked and "L" or "U") .. ":" .. s.name .. ":" .. n .. ":" .. attn_total .. ":" .. attn_alert)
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
			if s.current and attn_total > 0 then
				row_text ..= " · " .. attn_total .. (if attn_alert > 0 then "!" else "?")
				row_tone = if attn_alert > 0 then "error" elseif attn_wait > 0 then "warn" else "accent"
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
		pcall(refresh, cx)
		pcall(update_widget, cx)
		cx:toast("info", "Workspace: " .. target.name)
		return true
	elseif ev.act == "toggle" then
		local panes = mine(cx)
		if tern.kv.get("pinned") ~= false or #panes > 0 then
			tern.kv.set("pinned", false)
			for _, p in panes do
				cx.layout:close(p)
			end
		else
			tern.kv.set("pinned", true)
			opening = false
			last_fp = nil
			pcall(ensure_pinned, cx)
			pcall(refresh, cx)
		end
		model.invalidate()
		pcall(update_widget, cx)
		return true
	end
	return nil
end)

tern.on("canvas_action", function(ev: CanvasAction, cx: WindowCx): boolean?
	if ev.owner ~= tern.plugin.id then
		return nil
	end
	-- Action names may carry a payload after `=` (drag/drop), which the host may or may not split.
	local act_raw = ev.act or ""
	local act_name = string.match(act_raw, "^([^=]*)") or act_raw
	local kind, id = string.match(act_name, "^([%a_]+):?(%d*)$")
	local n = tonumber(id)


	local cur_focused = cx.session:focused()
	local cur_tab = if cur_focused then cx.session:tab_of(cur_focused) else nil
	local cur_term = if cur_tab then layout_mod.find_tab_terminal(cx, model.is_mine, cur_tab) else nil

	-- Cancel move mode via badge click
	if kind == "cancel_move" then
		tern.kv.set("moving_tab", nil)
		last_fp = nil
		refresh(cx)
		return true
	end

	-- Modifier-click reorder on tab rows (drag-free alternative)
	-- shift-click tab row = move up, alt-click = move down
	if kind == "tab" and n and ev.mods then
		local held: { [string]: boolean } = {}
		for _, m in ev.mods do
			held[m] = true
		end
		local my_pos: number? = nil
		for _, t in cx.session:tabs() do
			if t.id == n then
				my_pos = t.position
				break
			end
		end
		if my_pos then
			if held["shift"] and my_pos > 1 then
				cx.layout:order_tab(n, my_pos - 1)
				last_fp = nil
				refresh(cx)
				return true
			elseif held["alt"] then
				cx.layout:order_tab(n, my_pos + 1)
				last_fp = nil
				refresh(cx)
				return true
			end
		end
	end

	if kind == "ws" and n then
		local cur_s = cx.sessions:current().id
		if n == cur_s then
			-- Clicking the current workspace header folds/unfolds it; other headers switch.
			local collapsed = model.is_session_collapsed(n, true)
			tern.kv.set("fold_" .. n, not collapsed)
		else
			for _, s in cx.sessions:list() do
				if s.id == n then
					cx.sessions:switch(n)
					break
				end
			end
		end
	elseif kind == "fold" and n then
		local cur_s = cx.sessions:current().id
		local is_curr = (n == cur_s)
		local cur_collapsed = model.is_session_collapsed(n, is_curr)
		tern.kv.set("fold_" .. n, not cur_collapsed)
	elseif kind == "toggle_lock" and n then
		-- Interactive lock toggle
		for _, s in cx.sessions:list() do
			if s.id == n then
				if s.locked then
					cx.sessions:unlock(n)
					cx:toast("info", s.name .. " unlocked")
				else
					cx.sessions:lock(n)
					cx:toast("info", s.name .. " locked")
				end
				break
			end
		end
	elseif kind == "color_tab" and n then
		-- Cycle and persist tab color tag
		local cur_c: TabColor? = nil
		for _, t in cx.session:tabs() do
			if t.id == n then
				cur_c = t.color or tern.kv.get("tab_color_" .. n)
				break
			end
		end
		local next_c = view_mod.next_tab_color(cur_c)
		-- Tern 0.9.40 raises on an unknown tab; it may close between the draw and the click.
		local ok = pcall(function()
			cx.layout:color_tab(n, next_c)
		end)
		if ok then
			tern.kv.set("tab_color_" .. n, next_c)
		end
	elseif kind == "move" and n then
		-- Enter move mode for this tab
		tern.kv.set("moving_tab", n)
		cx:toast("info", "Pick a workspace to move this tab to")
	elseif kind == "movehere" and n then
		local moving = tern.kv.get("moving_tab")
		if moving then
			local moved, mferr = move_tab_to_session(cx, moving, n)
			tern.kv.set("moving_tab", nil)
			if not moved and mferr then
				cx:toast("error", "Move failed", mferr)
			end
		end
	elseif kind == "ren" and n then
		rename_workspace(cx, n)
	elseif kind == "close" and n then
		for _, s in cx.sessions:list() do
			if s.id == n and not s.locked then
				cx.sessions:close(n)
				break
			end
		end
	elseif kind == "unpark" and n then
		local ok_un, unparked, unpark_err = pcall(function()
			return cx.layout:unpark(n)
		end)
		if not (ok_un and unparked) then
			cx:toast("error", "Unpark failed", tostring(unpark_err or unparked))
		end
	elseif kind == "close_tab" and n then
		layout_mod.close_tab(cx, n)
	elseif kind == "new_tab" and n then
		-- Create tab in designated workspace
		local cur_s = cx.sessions:current().id
		if n ~= cur_s then
			cx.sessions:switch(n)
		end
		local cwd = get_session_cwd(cx, n)
		cx.layout:new_tab({ cwd = cwd }, { focus = true })
	elseif kind == "new" then
		-- Smart workspace creation with context inheritance
		local cwd, name = current_context(cx)
		cx.sessions:create({ name = name, cwd = cwd })
	elseif kind == "tab" and n then
		local target_tab: TabInfo? = nil
		for _, t in cx.session:tabs() do
			if t.id == n then
				target_tab = t
				break
			end
		end

		if target_tab then
			local cur_s = cx.sessions:current().id
			-- Restore the source tab's terminal before leaving, so the old tab is not left
			-- focused on its sidebar canvas after a cross-workspace jump.
			if cur_term then
				cx.layout:focus(cur_term)
			end
			if target_tab.session ~= cur_s then
				cx.sessions:switch(target_tab.session)
			end
			local dest_term = layout_mod.find_tab_terminal(cx, model.is_mine, n) or target_tab.pane
			if dest_term then
				cx.layout:focus(dest_term)
			end
		end
	else
		return nil
	end

	model.invalidate()
	last_fp = nil
	refresh(cx)
	return true
end)


-- Background OS notifications: post once when a pane starts waiting or alerts (cx:notify is a
-- no-op while Tern is active), clear the notification when the state ends.
local attn_notified: { [number]: string } = {}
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
			if p.alert and not model.is_mine(cx, p.pane) and cur_state[p.pane] ~= "waiting" then
				cur_state[p.pane] = "alert"
			end
		end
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
	local ok_p, pinfo = pcall(function() return cx.session:pane(pane) end)
	if ok_p and pinfo then
		cx.layout:focus(pane)
		last_fp = nil
		refresh(cx)
		return
	end
	-- The block lives in another workspace: find its session by probing each one.
	local ok_s, sessions = pcall(function() return cx.sessions:list() end)
	if not ok_s or not sessions then
		return
	end
	local origin = cx.sessions:current().id
	for _, s in sessions do
		if s.id ~= origin then
			pcall(function() cx.sessions:switch(s.id) end)
			local ok_f, found = pcall(function() return cx.session:pane(pane) end)
			if ok_f and found then
				pcall(function() cx.layout:focus(pane) end)
				last_fp = nil
				refresh(cx)
				return
			end
		end
	end
	pcall(function() cx.sessions:switch(origin) end)
end)

-- Single cache lifetime per poll cycle; caches invalidated on any mutation
local poll_counter = 0

local function poll(cx: WindowCx?)
	tern.timer(250, poll)
	if cx then
		poll_counter = (poll_counter + 1) % 4
		model.invalidate()
		if poll_counter == 0 then
			pcall(model.auto_close_empty_tabs, cx)
			pcall(model.deduplicate_sidebars, cx)
		end
		pcall(ensure_pinned, cx)

		-- Update the chrome snapshot for the pure status formatter
		local ok, cur = pcall(function() return cx.sessions:current() end)
		if ok and cur then
			set_status_name(cur.name)
		end

		pcall(update_widget, cx)
		pcall(check_notifications, cx)
		pcall(refresh, cx)
	end
end

tern.timer(100, poll)
-- Prevent sidebar canvas from splitting horizontally; redirect split to main terminal
tern.override("split_right", function(cx: WindowCx): boolean?
	local focused = cx.session:focused()
	if focused and model.is_mine(cx, focused) then
		local active_tab = cx.session:tab_of(focused)
		local term = if active_tab then layout_mod.find_tab_terminal(cx, model.is_mine, active_tab) else nil
		if term then
			cx.layout:focus(term)
			cx.layout:split(term, "right", nil, { focus = true })
		end
		return true
	end
	return nil
end)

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
	pcall(refresh, cx)
	pcall(update_widget, cx)
end)

tern.on("pane_closed", function(ev: PaneLifecycleEvent, cx: WindowCx)
	pane_fp[ev.pane] = nil
	pcall(model.auto_close_empty_tabs, cx)
	last_fp = nil
	model.invalidate()
	pcall(refresh, cx)
end)

tern.on("tab_created", function(_ev: TabEvent, cx: WindowCx)
	last_fp = nil
	model.invalidate()
	pcall(ensure_pinned, cx)
	pcall(refresh, cx)
end)

tern.on("tab_closed", function(ev: TabEvent, cx: WindowCx)
	-- Drop per-tab state so closed ids stop accumulating in kv and these tables.
	tern.kv.set("tab_color_" .. ev.tab, nil)
	tab_opening_times[ev.tab] = nil
	layout_mod.forget_tab(ev.tab)
	last_fp = nil
	model.invalidate()
	pcall(ensure_pinned, cx)
	pcall(refresh, cx)
end)

tern.on("focus", function(ev: any, cx: WindowCx)
	local tab_id = ev and ev.tab
	if tab_id and not syncing_ratios then
		local l = cx.session:layout(tab_id)
		local has_sb, sb_pane = model.tab_has_sidebar(cx, tab_id)
		if l and l.root and l.root.ratio and has_sb and sb_pane then
			if layout_mod.is_in_left_rail(l.root, sb_pane) then
				local cur_r = l.root.ratio
				local prev_known = layout_mod.known_ratio(tab_id)
				if prev_known and math.abs(cur_r - prev_known) > 0.015 then
					layout_mod.record_ratio(cur_r)
				end
				layout_mod.set_known_ratio(tab_id, cur_r)
			end
		end
	end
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
