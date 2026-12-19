--!nolint
-- Client-side UI bundle for the native Tern window sidebar slot (`sidebar.panel`).
-- Builds an imperative keyed tree through PaneUI (`ui.el`, `ui.text`, `ui.icon`, …),
-- receives the window model on `update`, and forwards user actions with `ui.send`.

local S = {
	parent = {} :: { [string]: string },
	text = {} :: { [string]: string },
	class = {} :: { [string]: string },
	icon = {} :: { [string]: string },
	binds = {} :: { [string]: { [string]: boolean } },
	attrs = {} :: { [string]: { [string]: string } },
	order = {} :: { [string]: string },
	row_session = {} :: { [string]: number },
	in_move_mode = nil :: boolean?,
	model = nil :: any,
}

local MAX_PARKED_LABEL = 18

local function truncate(s: string, max: number): string
	if #s <= max then
		return s
	end
	local half = math.floor((max - 1) / 2)
	return string.sub(s, 1, half) .. "…" .. string.sub(s, -half)
end

local function ensure_el(ui, key: string, parent: string, tag: string): boolean
	if S.parent[key] then
		return false
	end
	ui.el(key, parent, tag)
	S.parent[key] = parent
	return true
end

local function forget_subtree(key: string)
	local parent = S.parent[key]
	local kids = {}
	for k, p in pairs(S.parent) do
		if p == key then
			table.insert(kids, k)
		end
	end
	if parent then
		S.order[parent] = nil
	end
	S.parent[key] = nil
	S.text[key] = nil
	S.class[key] = nil
	S.icon[key] = nil
	S.binds[key] = nil
	S.attrs[key] = nil
	S.row_session[key] = nil
	S.order[key] = nil
	for _, k in ipairs(kids) do
		forget_subtree(k)
	end
end

local function destroy(ui, key: string)
	if S.parent[key] then
		ui.remove(key)
		forget_subtree(key)
	end
end

local function set_class(ui, key: string, class: string)
	if S.class[key] ~= class then
		S.class[key] = class
		ui.classes(key, class)
	end
end

local function set_text(ui, key: string, text: string)
	if S.text[key] ~= text then
		S.text[key] = text
		ui.text(key, text)
	end
end

local function set_icon(ui, key: string, name: string)
	if S.icon[key] ~= name then
		S.icon[key] = name
		ui.icon(key, name)
	end
end

local function set_attr(ui, key: string, name: string, value: string?)
	local map = S.attrs[key]
	if not map then
		map = {}
		S.attrs[key] = map
	end
	if value == nil then
		if map[name] ~= nil then
			map[name] = nil
			ui.unset(key, name)
		end
		return
	end
	if map[name] ~= value then
		map[name] = value
		ui.attr(key, name, value)
	end
end

local function bind(ui, key: string, ev: string)
	local map = S.binds[key]
	if not map then
		map = {}
		S.binds[key] = map
	end
	if not map[ev] then
		map[ev] = true
		ui.bind(key, ev)
	end
end

local function reorder(ui, parent: string, keys: { string })
	local sig = table.concat(keys, "|")
	if S.order[parent] == sig then
		return
	end
	-- Reverse: insert each key before its already-placed successor; a forward pass
	-- scrambles downward/reverse moves.
	for i = #keys, 1, -1 do
		ui.insert(keys[i], parent, keys[i + 1])
	end
	S.order[parent] = sig
end

local function action(ui, key: string, act: string)
	ui.send(key, "action", act)
end

local function key_id(key: string, prefix: string): number?
	return tonumber(string.match(key, "^" .. prefix .. ":(%d+)$"))
end
local function tab_lookup(model: any, id: number): any?
	if not model or not model.tabs then
		return nil
	end
	for _, t in model.tabs do
		if t.id == id then
			return t
		end
	end
	return nil
end

local function session_lookup(model: any, id: number): any?
	if not model or not model.sessions then
		return nil
	end
	for _, s in model.sessions do
		if s.id == id then
			return s
		end
	end
	return nil
end

local function flag_badge(t: any): (string?, string?)
	if t.waiting then
		return "?", "warn"
	elseif t.busy then
		return "◐", "accent"
	elseif t.alert then
		return "!", "error"
	elseif t.is_agent then
		return "◆", "muted"
	end
	return nil, nil
end

local function tab_act_icon(ui, parent: string, key: string, icon_name: string, title: string, visible: boolean)
	ensure_el(ui, key, parent, "button")
	set_class(ui, key, if visible then "ws-ico ws-act" else "ws-ico ws-act wsp-hidden")
	set_attr(ui, key, "title", title)
	set_attr(ui, key, "aria-label", title)
	set_icon(ui, key, icon_name)
	bind(ui, key, "click")
end

local function ensure_fixed(ui)
	ensure_el(ui, "root", "", "div")
	set_class(ui, "root", "wsp")
	set_attr(ui, "root", "tabindex", "-1")

	ensure_el(ui, "body", "root", "div")
	set_class(ui, "body", "wsp-body")

	ensure_el(ui, "parked", "root", "div")
	set_class(ui, "parked", "ws-parked")
	ensure_el(ui, "parked_label", "parked", "div")
	set_class(ui, "parked_label", "ws-parked-label")
	ensure_el(ui, "parked_list", "parked", "div")
	set_class(ui, "parked_list", "ws-parked-list")

	ensure_el(ui, "foot", "root", "div")
	set_class(ui, "foot", "ws-foot")
	ensure_el(ui, "new_ws", "foot", "button")
	set_class(ui, "new_ws", "ws-new")
	set_text(ui, "new_ws", "+ Workspace")
	bind(ui, "new_ws", "click")
	ensure_el(ui, "cancel_move", "foot", "button")
	set_class(ui, "cancel_move", "ws-cancelmove")
	set_text(ui, "cancel_move", "Cancel move (esc)")
	bind(ui, "cancel_move", "click")
end

local function ensure_workspace(ui, s: any, model: any)
	local sid = s.id
	local gk = "ws:" .. sid
	local new_group = ensure_el(ui, gk, "body", "div")
	set_class(ui, gk, "ws")
	if new_group then
		ui.motion(gk, { flip = 160, exit = 100 })
	end

	local hk = "wshead:" .. sid
	ensure_el(ui, hk, gk, "div")
	set_class(ui, hk, "ws-head")
	set_attr(ui, hk, "role", "button")
	set_attr(ui, hk, "data-current", if s.current then "1" else "0")
	set_attr(ui, hk, "data-drop-accept", "t")
	bind(ui, hk, "click")
	bind(ui, hk, "contextmenu")
	bind(ui, hk, "drop")

	local ck = "wschev:" .. sid
	ensure_el(ui, ck, hk, "button")
	set_class(ui, ck, "ws-ico ws-chev")
	set_attr(ui, ck, "title", if s.collapsed then "Expand workspace" else "Fold workspace")
	set_attr(ui, ck, "aria-label", if s.collapsed then "Expand workspace" else "Fold workspace")
	set_icon(ui, ck, if s.collapsed then "chev-r" else "chev")
	bind(ui, ck, "click")

	local nk = "wsname:" .. sid
	ensure_el(ui, nk, hk, "span")
	set_class(ui, nk, "ws-name")
	set_text(ui, nk, s.name)

	-- Host badge appears only when the window spans several hosts.
	local hostk = "wshost:" .. sid
	ensure_el(ui, hostk, hk, "span")
	set_class(ui, hostk, if model.host_count > 1 and s.host_name then "ws-badge" else "ws-badge wsp-hidden")
	if model.host_count > 1 and s.host_name then
		set_text(ui, hostk, s.host_name)
		set_attr(ui, hostk, "data-tone", "muted")
		set_attr(ui, hostk, "title", "Host: " .. s.host_name)
	else
		set_attr(ui, hostk, "data-tone", nil)
		set_attr(ui, hostk, "title", nil)
	end

	local function badge(key: string, text: string?, tone: string)
		ensure_el(ui, key, hk, "span")
		if text then
			set_class(ui, key, "ws-badge")
			set_text(ui, key, text)
			set_attr(ui, key, "data-tone", tone)
		else
			set_class(ui, key, "ws-badge wsp-hidden")
			set_attr(ui, key, "data-tone", nil)
		end
	end

	badge("wswait:" .. sid, if s.waiting > 0 then s.waiting .. "?" else nil, "warn")
	badge("wsalert:" .. sid, if s.alert > 0 then s.alert .. "!" else nil, "error")
	badge("wsbusy:" .. sid, if s.busy > 0 then s.busy .. "◐" else nil, "accent")
	badge("wscnt:" .. sid, if s.collapsed then tostring(s.tab_count) else nil, "muted")

	local moving_t = if model.in_move_mode and model.moving_tab then tab_lookup(model, model.moving_tab) else nil
	local moving_session = moving_t and moving_t.session or nil
	local mhk = "wsmove:" .. sid
	ensure_el(ui, mhk, hk, "button")
	set_class(ui, mhk, if model.in_move_mode and sid ~= moving_session then "ws-movehere" else "ws-movehere wsp-hidden")
	set_text(ui, mhk, "Move here")
	bind(ui, mhk, "click")

	local show_actions = model.show_buttons and not model.in_move_mode
	local addk = "wsadd:" .. sid
	tab_act_icon(ui, hk, addk, "plus", "New tab in workspace directory", show_actions)
	local renk = "wsren:" .. sid
	tab_act_icon(ui, hk, renk, "pen", "Rename workspace", show_actions)
	local lockk = "wslock:" .. sid
	tab_act_icon(ui, hk, lockk, "lock", if s.locked then "Locked: click to unlock" else "Unlocked: click to lock", show_actions)
	set_attr(ui, lockk, "data-locked", if s.locked then "1" else "0")
	local delk = "wsdel:" .. sid
	tab_act_icon(ui, hk, delk, "x", "Close workspace", show_actions and not s.locked and #model.sessions > 1)
	local sk = "wstrip:" .. sid
	ensure_el(ui, sk, gk, "div")
	set_class(ui, sk, if s.collapsed then "ws-strip wsp-hidden" else "ws-strip")
	set_attr(ui, sk, "data-drop-accept", "t")
	bind(ui, sk, "drop")
end

local function ensure_tab_row(ui, parent: string, t: any, s: any, model: any)
	local id = t.id
	local rk = "trow:" .. id
	local new_row = ensure_el(ui, rk, parent, "div")
	S.row_session[rk] = s.id
	set_class(ui, rk, "ws-tab")
	set_attr(ui, rk, "role", "button")
	set_attr(ui, rk, "data-active", if t.active then "1" else "0")
	set_attr(ui, rk, "data-moving", if model.moving_tab == id then "1" else nil)
	set_attr(ui, rk, "title", t.name)
	bind(ui, rk, "click")
	bind(ui, rk, "contextmenu")
	if new_row then
		ui.drag(rk, "t:" .. tostring(id), { threshold = 5, axis = "y" })
		ui.motion(rk, { flip = 160, exit = 100 })
	end

	local gk = "tglyph:" .. id
	ensure_el(ui, gk, rk, "span")
	set_class(ui, gk, "ws-tab-glyph")
	set_icon(ui, gk, "branch")

	local nk = "tname:" .. id
	ensure_el(ui, nk, rk, "span")
	set_class(ui, nk, "ws-tab-name")
	set_text(ui, nk, t.name)

	local ck = "tcolor:" .. id
	ensure_el(ui, ck, rk, "button")
	local show_tag = model.show_tags and not model.in_move_mode
	set_class(ui, ck, if show_tag then "ws-tag" else "ws-tag wsp-hidden")
	if t.color then
		set_attr(ui, ck, "data-color", t.color)
		set_text(ui, ck, if model.show_labels then "● " .. t.color else "●")
	else
		set_attr(ui, ck, "data-color", nil)
		set_text(ui, ck, "◇")
	end
	set_attr(ui, ck, "title", "Cycle color tag")
	bind(ui, ck, "click")

	local stk = "tstat:" .. id
	ensure_el(ui, stk, rk, "span")
	local ftext, ftone = flag_badge(t)
	if ftext then
		set_class(ui, stk, "ws-badge")
		set_text(ui, stk, ftext)
		set_attr(ui, stk, "data-tone", ftone)
	else
		set_class(ui, stk, "ws-badge wsp-hidden")
		set_attr(ui, stk, "data-tone", nil)
	end

	local mv = "tcancel:" .. id
	ensure_el(ui, mv, rk, "button")
	set_class(ui, mv, if model.moving_tab == id then "ws-cancel" else "ws-cancel wsp-hidden")
	set_text(ui, mv, "◀ moving")
	set_attr(ui, mv, "title", "Cancel move (Esc)")
	bind(ui, mv, "click")

	local movebk = "tmove:" .. id
	ensure_el(ui, movebk, rk, "button")
	local show_actions = model.show_buttons and not model.in_move_mode
	set_class(ui, movebk, if show_actions then "ws-ico ws-tabact" else "ws-ico ws-tabact wsp-hidden")
	set_attr(ui, movebk, "title", "Move tab to another workspace")
	set_attr(ui, movebk, "aria-label", "Move tab to another workspace")
	set_icon(ui, movebk, "forward")
	bind(ui, movebk, "click")

	local closek = "tclose:" .. id
	ensure_el(ui, closek, rk, "button")
	set_class(
		ui,
		closek,
		if show_actions and s.tab_count > 1 then "ws-ico ws-tabact" else "ws-ico ws-tabact wsp-hidden"
	)
	set_attr(ui, closek, "title", "Close tab")
	set_attr(ui, closek, "aria-label", "Close tab")
	set_icon(ui, closek, "x")
	bind(ui, closek, "click")
end

local function sync(ui, model: any)
	S.model = model
	ensure_fixed(ui)
	-- Scoped Escape (global tern.bind("esc") is rejected by Tern's preset).
	-- Register and focus only on mode transitions so polling never yanks focus from buttons.
	local in_move = model.in_move_mode == true
	if S.in_move_mode ~= in_move then
		S.in_move_mode = in_move
		ui.shortcut("root", "escape", if in_move then "cancel_move" else nil, { label = "Cancel tab move" })
		if in_move then
			ui.focus("root")
		end
	end

	-- Remove workspace groups whose session vanished.
	local keep_ws = {}
	for _, s in model.sessions do
		keep_ws["ws:" .. s.id] = true
	end
	local stale_ws = {}
	for key, parent in pairs(S.parent) do
		if parent == "body" and not keep_ws[key] then
			table.insert(stale_ws, key)
		end
	end
	for _, key in ipairs(stale_ws) do
		destroy(ui, key)
	end

	-- Parked panes sit under the current workspace, hidden while it is folded.
	local current_session: any? = nil
	for _, s in model.sessions do
		if s.current then
			current_session = s
			break
		end
	end
	local show_parked = current_session ~= nil and not current_session.collapsed and #model.parked > 0
	set_class(ui, "parked", if show_parked then "ws-parked" else "ws-parked wsp-hidden")
	if not show_parked then
		local stale_park = {}
		for key, parent in pairs(S.parent) do
			if parent == "parked_list" then
				table.insert(stale_park, key)
			end
		end
		for _, key in ipairs(stale_park) do
			destroy(ui, key)
		end
	else
		set_text(ui, "parked_label", "Parked (" .. #model.parked .. ")")
		local keep_park = {}
		local park_keys = {}
		for _, p in model.parked do
			local pk = "park:" .. p.pane
			keep_park[pk] = true
			ensure_el(ui, pk, "parked_list", "button")
			set_class(ui, pk, "ws-parked-item")
			set_text(ui, pk, truncate(p.title, MAX_PARKED_LABEL))
			set_attr(ui, pk, "title", p.title)
			bind(ui, pk, "click")
			table.insert(park_keys, pk)
		end
		local stale_park = {}
		for key, parent in pairs(S.parent) do
			if parent == "parked_list" and not keep_park[key] then
				table.insert(stale_park, key)
			end
		end
		for _, key in ipairs(stale_park) do
			destroy(ui, key)
		end
		reorder(ui, "parked_list", park_keys)
	end

	set_class(ui, "new_ws", if model.in_move_mode then "ws-new wsp-hidden" else "ws-new")
	set_class(ui, "cancel_move", if model.in_move_mode then "ws-cancelmove" else "ws-cancelmove wsp-hidden")

	-- Ensure workspace headers and strips in session order.
	local ws_keys = {}
	for _, s in model.sessions do
		ensure_workspace(ui, s, model)
		table.insert(ws_keys, "ws:" .. s.id)
	end
	reorder(ui, "body", ws_keys)

	-- Rows that left their session (or disappeared) are removed before recreation.
	local desired_rows = {}
	for _, t in model.tabs do
		desired_rows["trow:" .. t.id] = t
	end
	local stale_rows = {}
	for key, parent in pairs(S.parent) do
		local owner = S.row_session[key]
		if owner ~= nil then
			local t = desired_rows[key]
			if not t then
				table.insert(stale_rows, key)
			elseif t.session ~= owner then
				table.insert(stale_rows, key)
			end
		end
	end
	for _, key in ipairs(stale_rows) do
		destroy(ui, key)
	end

	for _, s in model.sessions do
		local strip_key = "wstrip:" .. s.id
		local row_keys = {}
		for _, t in model.tabs do
			if t.session == s.id then
				ensure_tab_row(ui, strip_key, t, s, model)
				table.insert(row_keys, "trow:" .. t.id)
			end
		end
		reorder(ui, strip_key, row_keys)
	end
end

local BUTTON_PREFIXES = {
	"new_ws",
	"cancel_move",
	"wschev:",
	"wsmove:",
	"wsadd:",
	"wsren:",
	"wslock:",
	"wsdel:",
	"tcolor:",
	"tcancel:",
	"tmove:",
	"tclose:",
	"park:",
}

local function is_button_key(key: string): boolean
	for _, prefix in BUTTON_PREFIXES do
		if string.sub(key, 1, #prefix) == prefix then
			return true
		end
	end
	return false
end

local function request_close_ws(ui, sid: number)
	local s = session_lookup(S.model, sid)
	if not s or s.locked or #S.model.sessions <= 1 then
		return
	end
	if s.busy > 0 or s.waiting > 0 then
		ui.confirm("wshead:" .. sid, {
			title = "Close workspace " .. s.name .. "?",
			message = "It has busy or waiting work.",
			confirm = "Close workspace",
			cancel = "Cancel",
			destructive = true,
			default = "cancel",
		})
	else
		action(ui, "wshead:" .. sid, "close_ws:" .. sid)
	end
end

local function handle_click(ui, key: string, target: string)
	-- Clicks on a nested button arrive at the parent row too; let only the button handle it.
	if target ~= key and is_button_key(target) then
		return
	end
	if key == "new_ws" then
		action(ui, key, "new_ws")
		return
	elseif key == "cancel_move" then
		action(ui, key, "cancel_move")
		return
	end
	local sid = key_id(key, "wschev")
	if sid then
		action(ui, key, "fold:" .. sid)
		return
	end
	sid = key_id(key, "wsmove")
	if sid then
		action(ui, key, "move_here:" .. sid)
		return
	end
	sid = key_id(key, "wsadd")
	if sid then
		action(ui, key, "new_tab:" .. sid)
		return
	end
	sid = key_id(key, "wsren")
	if sid then
		action(ui, key, "rename_ws:" .. sid)
		return
	end
	sid = key_id(key, "wslock")
	if sid then
		action(ui, key, "lock_ws:" .. sid)
		return
	end
	sid = key_id(key, "wsdel")
	if sid then
		request_close_ws(ui, sid)
		return
	end
	sid = key_id(key, "wshead")
	if sid then
		local s = session_lookup(S.model, sid)
		if s then
			if s.current then
				action(ui, key, "fold:" .. sid)
			else
				action(ui, key, "switch_ws:" .. sid)
			end
		end
		return
	end
	local tab_id = key_id(key, "trow")
	if tab_id then
		action(ui, key, "switch_tab:" .. tab_id)
		return
	end
	tab_id = key_id(key, "tcolor")
	if tab_id then
		action(ui, key, "color_tab:" .. tab_id)
		return
	end
	tab_id = key_id(key, "tcancel")
	if tab_id then
		local t = tab_lookup(S.model, tab_id)
		if t and S.model.moving_tab == tab_id then
			action(ui, key, "cancel_move")
		elseif t then
			action(ui, key, "switch_tab:" .. tab_id)
		end
		return
	end
	tab_id = key_id(key, "tmove")
	if tab_id then
		action(ui, key, "move_tab:" .. tab_id)
		return
	end
	tab_id = key_id(key, "tclose")
	if tab_id then
		action(ui, key, "close_tab:" .. tab_id)
		return
	end
	local pane_id = key_id(key, "park")
	if pane_id then
		action(ui, key, "unpark:" .. pane_id)
	end
end

local function open_menu(ui, key: string, ev: any)
	if string.sub(key, 1, 4) == "trow" then
		local id = tonumber(string.match(key, "^trow:(%d+)$"))
		local t = id and tab_lookup(S.model, id) or nil
		if not t then
			return
		end
		local ts = session_lookup(S.model, t.session)
		local last_tab = ts ~= nil and ts.tab_count <= 1
		local rows = {
			{ id = "switch", label = "Switch to tab" },
			{ id = "rename", label = "Rename tab…" },
			{ id = "color", label = "Cycle color tag" },
			{ id = "move", label = "Move to workspace…" },
			"-",
			{ id = "close", label = "Close tab", destructive = true, disabled = last_tab },
		}
		ui.menu(key, rows, { x = ev.clientX, y = ev.clientY })
	elseif string.sub(key, 1, 7) == "wshead:" then
		local sid = tonumber(string.sub(key, 8))
		local s = sid and session_lookup(S.model, sid) or nil
		if not s then
			return
		end
		local rows = {
			{ id = "new_tab", label = "New tab" },
			{ id = "rename", label = "Rename workspace…" },
			{ id = "lock", label = if s.locked then "Unlock workspace" else "Lock workspace" },
			"-",
			{ id = "close", label = "Close workspace", destructive = true, disabled = s.locked or #S.model.sessions <= 1 },
		}
		ui.menu(key, rows, { x = ev.clientX, y = ev.clientY })
	end
end

local function handle_menu(ui, key: string, value: string)
	if value == "" or value == nil then
		return
	end
	if string.sub(key, 1, 4) == "trow" then
		local id = tonumber(string.match(key, "^trow:(%d+)$"))
		if not id then
			return
		end
		if value == "switch" then
			action(ui, key, "switch_tab:" .. id)
		elseif value == "rename" then
			action(ui, key, "rename_tab:" .. id)
		elseif value == "color" then
			action(ui, key, "color_tab:" .. id)
		elseif value == "move" then
			action(ui, key, "move_tab:" .. id)
		elseif value == "close" then
			action(ui, key, "close_tab:" .. id)
		end
	elseif key_id(key, "wshead") then
		local sid = key_id(key, "wshead")
		if value == "new_tab" then
			action(ui, key, "new_tab:" .. sid)
		elseif value == "rename" then
			action(ui, key, "rename_ws:" .. sid)
		elseif value == "lock" then
			action(ui, key, "lock_ws:" .. sid)
		elseif value == "close" then
			request_close_ws(ui, sid)
		end
	end
end

local function handle_drop(ui, key: string, value: string)
	-- PaneUI drop value: payload .. "\t" .. index .. "\t" .. beforeKey.
	local payload, _index, before_key = string.match(value, "^(.-)\t([^\t]*)\t?(.*)$")
	if not payload then
		return
	end
	local tab_id = tonumber(string.match(payload, "^t:(%d+)$"))
	if not tab_id then
		return
	end
	if key_id(key, "wstrip") then
		local sid = key_id(key, "wstrip")
		local before_id = 0
		if before_key then
			before_id = tonumber(string.match(before_key, "^trow:(%d+)$")) or 0
		end
		action(ui, key, "drop_tab:" .. tab_id .. ":" .. sid .. ":" .. before_id)
	elseif string.sub(key, 1, 7) == "wshead:" then
		local sid = tonumber(string.sub(key, 8))
		if sid then
			action(ui, key, "drop_ws:" .. tab_id .. ":" .. sid)
		end
	end
end

return {
	mount = function(ui, model)
		sync(ui, model)
	end,
	update = function(ui, model)
		sync(ui, model)
	end,
	event = function(ui, ev)
		if ev.ev == "click" then
			handle_click(ui, ev.key, ev.target or ev.key)
		elseif ev.ev == "contextmenu" then
			open_menu(ui, ev.key, ev)
		elseif ev.ev == "menu" then
			handle_menu(ui, ev.key, ev.value)
		elseif ev.ev == "confirm" then
			if ev.value == "confirm" then
				local sid = key_id(ev.key, "wshead")
				if sid then
					action(ui, ev.key, "close_ws:" .. sid)
				end
			end
		elseif ev.ev == "drop" then
			handle_drop(ui, ev.key, ev.value)
		elseif ev.ev == "shortcut" then
			if ev.value == "cancel_move" then
				action(ui, ev.key, "cancel_move")
			end
		end
	end,
	unmount = function(_ui)
		S.parent = {}
		S.text = {}
		S.class = {}
		S.icon = {}
		S.binds = {}
		S.attrs = {}
		S.order = {}
		S.row_session = {}
		S.in_move_mode = nil
		S.model = nil
	end,
}
