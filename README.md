# workspaces-sidebar

> [!IMPORTANT]
> **This project is archived and no longer maintained.** [Tern](https://stencil.so/tern) now includes a built-in native sidebar, so this plugin is no longer needed. The repository is kept as-is for historical reference.

A pinned workspaces sidebar for [Tern](https://stencil.so/tern), Stencil's Rust-native neoterminal. Every session is a workspace, every tab is a row in a tree, and everything that needs your attention has a badge.

If you keep several agents and long-running commands going across sessions, you know the problem. You can't see which tab is waiting on you without cycling through all of them. This plugin fixes that.

![Workspaces sidebar in action](docs/demo.png)

## What you get

A native Tern window sidebar on the left. It lists your sessions as workspaces, with each session's tabs nested underneath. Each tab shows a live status badge:

| Badge | Meaning |
| --- | --- |
| ? | An agent is waiting for input |
| ◐ | A command is running |
| ! | A command failed |
| ◆ | An agent block |

Workspace headers show aggregate counts of the same badges, so you can see that something in a folded workspace needs you without opening it.

## Why sessions are workspaces

In Tern, a session is a named, persistent collection of tabs. The daemon keeps it alive when you close the window and across reboots. That is already what most people mean by "workspace", so the plugin doesn't invent a new concept. It reads your sessions and draws them as a tree. Nothing to configure, nothing to migrate.

## Features

### Navigation

Click a workspace name to switch to it. Click any tab to jump straight there. This works across workspaces, in one click, with no switch-then-pick step.

Workspaces also have keyboard jumps (Cmd+Alt+1 to 9). `Workspaces: next needing attention` (Cmd+Alt+Shift+A) goes to the first tab with a waiting agent, an alert or a failed command. If nothing needs you, it toasts "All tasks clear". I use this one more than any other binding.

The status line shows the current workspace name. Click it to toggle the sidebar.

### Keeping it tidy

Each workspace folds with its chevron; clicking the current workspace header also folds or unfolds it. A collapsed workspace shows its tab count.

Tabs can carry color tags. Click the color badge to cycle through Tern's native tab colors: blue, green, yellow, orange, red, purple, teal, pink. Tags persist across restarts.

To move a tab to another workspace, click its `⇥` badge, then click `Move here` on the target header (`Esc` cancels), or run `Workspaces: move tab to workspace...` from the command palette. To reorder inside a workspace, drag the tab row, or use `Workspaces: move active tab up` / `down` from the palette.
### Creating and closing

The `+` on a workspace header opens a new tab in that workspace's directory. `+ Workspace` at the bottom creates a session named after your current folder and opens it there. If the name is taken, it dedups.

To rename a workspace, click the `✎` icon on its header, or run `Workspaces: rename workspace` from the palette to open an inline prompt. Renaming updates both the sidebar and status line instantly without switching your active workspace.

`✕` closes a tab or an unlocked workspace. Accidental workspace closure is prevented by locking it with the 🔒/🔓 button. When a session ends (from another window, `tern kill session`, or an `--end-on-success` block), its fold state is cleaned up and the sidebar redraws immediately.

### Layout and focus

The sidebar is one native Tern window panel (`sidebar.panel` slot) shared by every tab; switching tabs never rebuilds it. Drag a divider to resize it; the size persists across tabs.

Focus behaves. Clicking around the sidebar never leaves focus stranded on it, and switching tabs restores the terminal focus of the tab you're going to. Rapid tab switching and focus changes are debounced so you never hit frame budget limits.
Right-click rows and workspace headers for context menus (rename, color, move, close).

Paths come in two styles: **smart** (shows folder basename, or `parent/basename` for generic directories like `src`) and **fish** (abbreviates parents to single characters like `~/W/p/tern-sidebar`). Color tag labels can be shown or hidden.
## Install

You need Tern (closed beta). From a git URL:

```sh
tern plugin install github.com/rezhajulio/workspaces-sidebar
```

Or from a local checkout:

```sh
tern plugin link .
tern plugin reload
```

## Commands and keybindings

Palette commands and keyboard shortcuts:

| Command | Binding | Description |
| --- | --- | --- |
| `Workspaces: toggle sidebar` | `Cmd+Alt+Shift+B` | Show or hide the sidebar across all tabs |
| `Workspaces: next needing attention` | `Cmd+Alt+Shift+A` | Jump to first tab with waiting agent, alert, or failed command |
| `Workspaces: next` | `Cmd+Alt+Shift+]` | Step forward to the next workspace |
| `Workspaces: previous` | `Cmd+Alt+Shift+[` | Step backward to the previous workspace |
| `Workspaces: go to 1` … `9` | `Cmd+Alt+1` … `9` | Jump directly to workspace 1 through 9 |
| `Workspaces: new` | — | Create and seed a new workspace from current directory |
| `Workspaces: rename workspace` | — | Prompt to rename the active workspace |
| `Workspaces: move tab to workspace...` | — | Pick a target workspace for the focused tab |
| `Workspaces: rename active tab` | — | Name the focused tab (empty restores the default label) |
| `Workspaces: switch to tab...` | — | Fuzzy picker across every workspace and tab, grouped by workspace |
| `Workspaces: clear alerts` | — | Clear alert badges in the current workspace without moving focus |
| `Workspaces: move active tab up` | — | Move the focused tab one position earlier in its workspace |
| `Workspaces: move active tab down` | — | Move the focused tab one position later in its workspace |
| `Workspaces: cycle active tab color` | — | Cycle through the 8 native tab colors on focused tab |
| `Workspaces: toggle path style (smart / fish)` | — | Switch between smart basename and fish abbreviated paths |
| `Workspaces: toggle color tags` | — | Show or hide colored dot indicators on tabs |
| `Workspaces: toggle color tag labels` | — | Show or hide textual color names |
| `Workspaces: toggle action buttons` | — | Show or hide interactive action buttons (+, ✎, 🔒, ⇥, ✕) |

Mouse actions on the sidebar:

| Action | Target / Gesture |
| --- | --- |
| Switch workspace | Click another workspace name |
| Fold / unfold current workspace | Click the current workspace header (chevron name) |
| Jump to tab | Click tab row |
| Rename workspace | Click `✎` icon |
| New tab in workspace cwd | Click `+` on workspace header |
| New workspace from current cwd | Click `+ Workspace` at bottom of rail |
| Close tab | Click `✕` on tab row |
| Close workspace | Click `✕` on workspace header (unlocked only) |
| Lock / unlock workspace | Click `🔒` / `🔓` icon |
| Cycle tab color tag | Click the color indicator circle |
| Move tab between workspaces | Click `⇥` badge, then `Move here` on target (or run `Workspaces: move tab to workspace...` from the command palette) |
| Reorder tab in workspace | Drag the tab row inside its workspace, or use palette up/down |
| Toggle sidebar | Click the workspace name segment in the status line |

## Toggles and settings

Settings are persisted across Tern restarts via `tern.kv`:

| Setting | Default | Description |
| --- | --- | --- |
| `path_style` | `"smart"` | Directory formatting: `"smart"` vs `"fish"` |
| `color_tags_enabled` | `true` | Show or hide color tags on tabs |
| `color_labels_enabled` | `false` | Show textual color tag labels beside glyphs |
| `pinned` | `true` | Pinned sidebar rail visibility |
| `action_buttons_enabled` | `true` | Show or hide action buttons (+, ✎, 🔒, ⇥, ✕) |

The plugin also registers a top-bar **Workspaces** widget (Tern 0.9.35+) showing the current workspace and its tab count; click it to toggle the sidebar. Its hover card lists every workspace with a tab-count meter and, with up to six workspaces, a segmented tabs row for one-click switching (Tern 0.9.61+).

Background alerts and waiting agents post an OS notification via `cx.notify` when Tern is not the active app; clicking it switches to the workspace and focuses the block. Parked panes of the current workspace show in a `⏸ Parked (N)` row — click one to unpark it. With more than one attached host, workspace headers carry a host badge and the widget lists host states.

## How it works, and what it can't do

The plugin mounts one native Tern window sidebar (`sidebar.panel` slot, `tern.ui.mount` + `[ui.sidebar]` bundle in `ui.luau`), so tab switches never rebuild it and there is one sidebar per window instead of one canvas pane per tab.

Updates are event-driven: shell directory changes (`cwd`), command lifecycle (`command_started`/`command_finished`), agent status transitions (`agent_state`/`agent_finished`), and session teardown (`session_ended`) trigger debounced redraws within 30ms, backed by a 250ms polling loop for asynchronous state.

Some things are stashed until Tern exposes the APIs they need: session notes and filter chips.

Drag-and-drop uses the `ui.drag`/`drop` API of the `sidebar.panel` bundle, so the dragged tab id travels in our payload.
## Development

```sh
tern plugin link .
tern plugin reload
tern plugin list --json
```

Layout of the repo:

| File | Role |
| --- | --- |
| `plugin.toml` | Manifest |
| `window.luau` | Wiring |
| `format.luau` | Formatting helpers |
| `model.luau` | State |
| `layout.luau` | Layout |
| `ui.luau` | Native sidebar bundle |
| `sidebar.css` | Bundle styles |
| `tern.d.luau` | Types, regenerate with `tern plugin types .` |
| `check_test.py` | Manifest and action parser asserts |

## License

MIT. See [LICENSE](LICENSE).
