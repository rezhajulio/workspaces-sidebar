--!strict
-- Sidebar geometry: ratio memory, divider sync, tab terminal/close ops.

local MIN_RATIO = 0.12
local MAX_RATIO = 0.40
local RATIO_TOLERANCE = 0.015
local DEFAULT_RATIO = 0.16
local MIN_COLS_EST = 80
local MAX_COLS_EST = 600
local DEFAULT_COLS_EST = 180

local layout_mod = {}
local tab_known_ratios: { [number]: number } = {}
local tab_known_shapes: { [number]: string } = {}
local tab_clamped: { [number]: { shape: string, target: number } } = {}

function layout_mod.target_ratio(): number
	local r = tern.kv.get("sidebar_ratio")
	if type(r) == "number" and layout_mod.ratio_valid(r) then
		return r
	end
	return DEFAULT_RATIO
end

-- True when `ratio` is a share the sidebar split can actually hold.
-- `canvas_resized` reports one share per pane, so sizes[1] is checked through here.
function layout_mod.ratio_valid(ratio: number?): boolean
	if ratio == nil then
		return false
	end
	return ratio >= MIN_RATIO and ratio <= MAX_RATIO
end

-- Persists a user-chosen sidebar width as the cross-tab target; nil when unusable.
-- Only user drags (canvas_resized, focus fallback) come here: match_ratio snaps layouts
-- programmatically and must never rewrite the target.
function layout_mod.record_ratio(ratio: number?): number?
	if ratio == nil or not layout_mod.ratio_valid(ratio) then
		return nil
	end
	tern.kv.set("sidebar_ratio", ratio)
	return ratio
end

-- Window VM exposes no cols; calibrate from observed resize deltas
function layout_mod.estimated_window_cols(): number
	local est = tern.kv.get("cols_est")
	if type(est) == "number" and est >= MIN_COLS_EST and est <= MAX_COLS_EST then
		return est
	end
	return DEFAULT_COLS_EST
end

function layout_mod.calibrate_cols(cells: number, delta_ratio: number)
	if cells * delta_ratio > 0 and math.abs(delta_ratio) > 0.008 and math.abs(cells) >= 3 then
		local est = math.floor(math.abs(cells / delta_ratio) + 0.5)
		if est >= MIN_COLS_EST and est <= MAX_COLS_EST then
			tern.kv.set("cols_est", est)
		end
	end
end

-- Computes a pane's share of total window width and whether it sits on the far-left edge.
-- Traversing horizontal ("right") splits multiplies width shares; vertical ("down") splits
-- preserve width share across stacked panes.
function layout_mod.pane_width_share(tree: TabTree?, pane: number): (number?, boolean)
	local function walk(t: TabTree?, share: number, on_left: boolean): (number?, boolean)
		if not t then
			return nil, false
		end
		if t.pane == pane then
			return share, on_left
		end
		if t.split == "down" then
			local s1, l1 = walk(t[1], share, on_left)
			if s1 then
				return s1, l1
			end
			return walk(t[2], share, on_left)
		else
			local r = t.ratio or 0.5
			local s1, l1 = walk(t[1], share * r, on_left)
			if s1 then
				return s1, l1
			end
			return walk(t[2], share * (1 - r), false)
		end
	end
	return walk(tree, 1.0, true)
end

-- Topology signature of a TabTree excluding ratios, used to distinguish user divider
-- drags from split/column additions or removals.
function layout_mod.tree_signature(tree: TabTree?): string
	if not tree then
		return ""
	end
	if tree.pane then
		return tostring(tree.pane)
	end
	local s = if tree.split == "down" then "d" else "r"
	return s .. "(" .. layout_mod.tree_signature(tree[1]) .. "," .. layout_mod.tree_signature(tree[2]) .. ")"
end

-- Snap a tab's sidebar split to target window-width ratio; converges in ≤8 hops
function layout_mod.is_snap_blocked(tab_id: number, shape: string, target: number): boolean
	local b = tab_clamped[tab_id]
	return b ~= nil and b.shape == shape and math.abs(b.target - target) < 1e-4
end

function layout_mod.clear_snap_blocked(tab_id: number)
	tab_clamped[tab_id] = nil
end

function layout_mod.match_ratio(
	cx: WindowCx,
	_is_mine: (WindowCx, number) -> boolean,
	pane: number,
	tab_id: number,
	target: number
)
	local cols = layout_mod.estimated_window_cols()
	local blocked = false
	for _ = 1, 8 do
		local l = cx.session:layout(tab_id)
		if not l or not l.root or not l.root.split then
			break
		end
		local cur, on_left = layout_mod.pane_width_share(l.root, pane)
		if not cur or not on_left then
			break
		end
		local diff = target - cur
		if math.abs(diff) < RATIO_TOLERANCE then
			break
		end
		local cells = math.floor(diff * cols + (if diff > 0 then 0.5 else -0.5))
		if cells == 0 then
			cells = if diff > 0 then 1 else -1
		end
		local ok = cx.layout:resize(pane, "right", cells)
		if not ok then
			blocked = true
			break
		end
		local l_after = cx.session:layout(tab_id)
		if not l_after or not l_after.root then
			break
		end
		local cur_after = layout_mod.pane_width_share(l_after.root, pane)
		if not cur_after then
			break
		end
		local delta = cur_after - cur
		if math.abs(delta) < 1e-4 or delta * cells <= 0 then
			blocked = true
			break
		end
		layout_mod.calibrate_cols(cells, delta)
		local est = math.floor(math.abs(cells / delta) + 0.5)
		if est >= MIN_COLS_EST and est <= MAX_COLS_EST then
			cols = est
		else
			cols = layout_mod.estimated_window_cols()
		end
	end
	local l_end = cx.session:layout(tab_id)
	if l_end and l_end.root then
		local shape_end = layout_mod.tree_signature(l_end.root)
		local cur_end = layout_mod.pane_width_share(l_end.root, pane)
		if cur_end then
			layout_mod.set_known_ratio(tab_id, cur_end)
		end
		layout_mod.set_known_shape(tab_id, shape_end)
		if blocked and cur_end and math.abs(target - cur_end) >= RATIO_TOLERANCE then
			tab_clamped[tab_id] = { shape = shape_end, target = target }
		else
			tab_clamped[tab_id] = nil
		end
	end
end

-- What a tab's divider actually measures right now. Kept apart from `target_ratio`
-- (the user's saved width): `match_ratio` writes here, so a plugin-driven snap is never
-- later mistaken for a user drag by the focus/ensure_pinned fallbacks.
function layout_mod.known_ratio(tab_id: number): number?
	return tab_known_ratios[tab_id]
end

function layout_mod.set_known_ratio(tab_id: number, ratio: number)
	if layout_mod.ratio_valid(ratio) then
		tab_known_ratios[tab_id] = ratio
	end
end

function layout_mod.known_shape(tab_id: number): string?
	return tab_known_shapes[tab_id]
end

function layout_mod.set_known_shape(tab_id: number, shape: string)
	if shape ~= "" then
		tab_known_shapes[tab_id] = shape
	end
end

-- True if pane sits on the tab's far-left edge (never in the right half of a horizontal split)
function layout_mod.is_in_left_rail(tree: TabTree?, pane: number): boolean
	local share, on_left = layout_mod.pane_width_share(tree, pane)
	return share ~= nil and on_left
end

-- The tab's non-sidebar pane (terminal/agent/file); nil when the tab is sidebar-only
function layout_mod.find_tab_terminal(cx: WindowCx, is_mine: (WindowCx, number) -> boolean, tab_id: number): number?
	local l = cx.session:layout(tab_id)
	if not l or not l.root then
		return nil
	end
	local function find_leaf(tree: TabTree?): number?
		if not tree then
			return nil
		end
		if tree.pane and not is_mine(cx, tree.pane) then
			return tree.pane
		end
		return find_leaf(tree[2]) or find_leaf(tree[1])
	end
	return find_leaf(l.root)
end

-- Leftmost non-sidebar pane in the tab (used when mounting/repositioning the left sidebar)
function layout_mod.find_leftmost_terminal(cx: WindowCx, is_mine: (WindowCx, number) -> boolean, tab_id: number): number?
	local l = cx.session:layout(tab_id)
	if not l or not l.root then
		return nil
	end
	local function find_leaf(tree: TabTree?): number?
		if not tree then
			return nil
		end
		if tree.pane and not is_mine(cx, tree.pane) then
			return tree.pane
		end
		return find_leaf(tree[1]) or find_leaf(tree[2])
	end
	return find_leaf(l.root)
end

-- Close every pane in a tab (terminal + sidebar alike), destroying the tab
function layout_mod.close_tab(cx: WindowCx, tab_id: number)
	local l = cx.session:layout(tab_id)
	if not l or not l.root then
		return
	end
	local to_close = {}
	local function collect(t: TabTree?)
		if not t then
			return
		end
		if t.pane then
			table.insert(to_close, t.pane)
		end
		collect(t[1])
		collect(t[2])
	end
	collect(l.root)
	for _, pane in to_close do
		cx.layout:close(pane)
	end
end

return layout_mod
