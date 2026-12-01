# clux reference

Detail that the [README](../README.md) leaves out.

## Manual setup

Use this section only if you do not want `/clux:setup` to edit your tmux config.

Add the notification display to `status-left` or `status-right` in `tmux.conf`:

```bash
set -g status-left "#(~/.config/clux/scripts/show-notification.sh) "
```

Recommended settings:

```bash
set -g status-interval 1
set -g monitor-bell on
set -g bell-action any
```

`status-interval 1` gives a fast redraw. The busy glyph on the clux session bar advances one frame each interval, so `1` gives approximately one frame each second. `/clux:setup` reports this setting on an existing config. It does not write it there.

### TPM

Add to `~/.tmux.conf`, then press `prefix + I`:

```bash
set -g @plugin 'ai-advanced-futures/clux'
```

Then add the hooks to `~/.claude/settings.json` under `"hooks"`:

```json
{
  "Stop": [{ "matcher": "", "hooks": [{ "type": "command", "command": "~/.tmux/plugins/clux/hooks/notify-tmux.sh", "timeout": 5 }] }],
  "StopFailure": [{ "matcher": "", "hooks": [{ "type": "command", "command": "~/.tmux/plugins/clux/hooks/notify-tmux.sh", "timeout": 5 }] }],
  "Notification": [{ "matcher": "", "hooks": [{ "type": "command", "command": "~/.tmux/plugins/clux/hooks/notify-tmux.sh", "timeout": 5 }] }],
  "TeammateIdle": [{ "matcher": "", "hooks": [{ "type": "command", "command": "~/.tmux/plugins/clux/hooks/notify-tmux.sh", "timeout": 5 }] }]
}
```

The plugin's own `hooks/hooks.json` is the complete list. It also registers `agent-state.sh` on the same events, plus `SessionStart` and `SessionEnd`, for the agent-state column. Copy that file if you want the bar's state glyphs too.

Add to your status bar:

```bash
set -g status-left "#(~/.tmux/plugins/clux/scripts/show-notification.sh) "
```

## Configuration

| Option | Default | Description |
|--------|---------|-------------|
| `@claude-notify-file` | `~/.config/tmux/claude_notification` | Queue file path of the `default` server. Each other server adds its name: `<path>-<server name>` |
| `@claude-notify-jump` | `N` | Jump to notification source |
| `@claude-notify-dismiss` | `` ` `` | Dismiss top notification |
| `@claude-notify-bg` | `#EBCB8B` | Background color (Nord) |
| `@claude-notify-fg` | `#2E3440` | Foreground color (Nord) |
| `@claude-notify-sound` | `on` | `on`, `off`, or custom command (the global fallback for every type below) |
| `@claude-notify-<type>-visual` | see below | Status-bar badge (and, for an agents workspace, the desktop banner and jump entry) for one type |
| `@claude-notify-<type>-sound` | see below | `on`, `off`, or a custom command, for one type |
| `@claude-notify-<type>-sound-file` | OS default | Sound file for one type |
| `@clux-filter-mark` | `⊘ filtered` | The status-bar mark when the repo of the active pane has notification filters. An empty value turns it off |

### One queue for each tmux server

Each tmux server has its own queue, so a server shows only the notifications of its own sessions. The server name is the name the identity chip shows: the `@server_name` server option, or else the socket name (`tmux -L <name>`). The server named `default` (plain `tmux`) uses the path of `@claude-notify-file`. Another server adds `-<name>` to that path, for example `~/.config/tmux/claude_notification-work`.

- A Claude in a tmux pane writes to the queue of its own server.
- A background agent writes to the queue of the server that holds its `claude agents` dashboard. clux finds that server from the live `tmux` processes. When no dashboard matches, the notification goes to the `default` server.
- A script that renames a server runs `~/.config/clux/scripts/rename-notify-file.sh OLD NEW` after the rename. The waiting notifications then move to the new name.

`<type>` names what Claude Code told clux. A notification is for an event that can need you: the session is blocked, or stopped, until you act. `/clux:setup` asks about these three types:

| Type | Claude Code event | Visual / sound default |
|------|-------------------|------------------------|
| `notification` | `Notification` — Claude waits for you: a permission (`permission_prompt`, and `worker_permission_prompt` for a teammate), `idle_prompt`, `agent_needs_input`, an MCP elicitation dialog, a sign-in that was not saved (`auth_storage_failure`) | on / on |
| `failure` | `StopFailure` — the turn ended on an API error (rate limit, overloaded, billing, auth). Also `Notification: agent_completed` when a background agent failed | on / on |
| `quota` | `Notification: quota_auto_resume_stale`, `quota_auto_resume_disabled` — Claude paused on a usage quota and does not resume by itself | on / on |

Sound defaults to `off` on a machine with no audio player. For each type, `/clux:setup` gives four answers: visual and sound, visual only, sound only, or nothing.

The other events need no action from you. They change the marks in the session bar, and `/clux:setup` does not ask about them. Each has a type with the default off / off. You can set its options in your own tmux config, and `/clux:setup` and `/clux:upgrade` keep a value that is set:

| Type | Claude Code event | Bar |
|------|-------------------|-----|
| `stop` | `Stop`, and `Notification: agent_completed` when a background agent finished | the finished mark |
| `prompt` | `UserPromptSubmit` | the busy mark |
| `teammate` | `TeammateIdle` — the teammate sends its result to the lead by itself | no mark |
| `sessionend` | `SessionEnd` | the mark goes away |

clux ignores `Notification: quota_auto_resume_fired`, because Claude resumed by itself.

Example overrides:

```bash
set -g @claude-notify-bg "colour214"
set -g @claude-notify-fg "colour0"
set -g @claude-notify-sound "off"
```

## Colors

The bar that clux draws uses the [Nord](https://www.nordtheme.com) palette. The Nord values are the defaults of `@claude-notify-bg`, `@claude-notify-fg`, each `@clux-bar-*-style` and each `@clux-agent-*-color`. `/clux:setup` does not read colors from your theme. To use other colors, set the options in your tmux.conf.

## Theme Examples

### Catppuccin

```bash
set -g @claude-notify-bg "#f9e2af"
set -g @claude-notify-fg "#1e1e2e"
```

### Powerline

```bash
set -g status-left "#(~/.config/clux/scripts/show-notification.sh)#[fg=colour235,bg=colour252,bold] #S "
```

### Minimal

```bash
set -g @claude-notify-bg "default"
set -g @claude-notify-fg "yellow"
```

## Agent view

Claude Code ≥ v2.1.139 supports background agent sessions. You can inspect them with `claude agents` inside any terminal, which opens the agent dashboard. clux integrates with this workflow.

### How it works

When a background agent session needs attention (permission prompt, idle, an MCP dialog), Claude Code fires a `Notification` hook; when it finishes, `Stop`; when its turn dies on an API error, `StopFailure`. For each one whose `@claude-notify-<type>-visual` is on, clux:

1. Appends a `<marker> agents / <label>` entry to the notification queue so the status bar lights up — `⚡` needs you, `✓` finished, `✗` failed (with the error type), `⏳` paused on quota.
2. Fires a direct desktop notification (macOS banner via `osascript`; falls back to `terminal-notifier` if available).
3. Keeps the entry until you jump to it (`prefix m`) or dismiss it. A newer event for the same session replaces the older entry, so a session that finishes after asking shows `✓`, not both.

The agent-state column in the bar (`*` busy, `!` needs you, `v` finished, `x` failed) is written by the same hooks and needs no option — see `/clux:setup`.

### Navigation

Press `prefix m` (the jump key) from any tmux window. clux routes to the correct dashboard among all open sessions using a three-level cascade:

1. **Fast-path:** jumps directly to the pane recorded in the notification entry (stored as `TMUXSID:WID:PID`), targeting the exact session that owns the waiting agent.
2. **cwd re-resolve:** if the recorded pane is gone, re-scans all panes whose window name matches `@clux-agent-window` and picks the one whose working directory is the longest prefix of the agent's cwd.
3. **Fallback:** if no match is found, opens a new window running `claude agents`.

### Configuration

These tmux options apply to the reader/jump side (status bar and key handler). In v1 the writer (agent hook) uses hardcoded defaults; sidecar-config support is a future enhancement.

| Option | Default | Description |
|--------|---------|-------------|
| `@clux-agent-visual` | `on` | Show `⚡` entry in tmux status bar |
| `@clux-agent-sound` | `on` | Play sound when agent needs attention |
| `@clux-agent-desktop` | `on` | Fire macOS desktop notification |
| `@clux-agent-osc` | `9` | OSC code for terminal sequence (9 = iTerm2 growl) |
| `@clux-agent-marker` | `⚡` | Status bar prefix marker for agent entries |
| `@clux-agent-window` | `agents` | tmux window name that hosts the claude agents dashboard — used as the primary routing anchor for multi-session jump |
| `@clux-agent-nav-key` | `Left` | key sent to the agents pane on arrival to return to the main list |

### Requirements

- Claude Code ≥ v2.1.139
- tmux running (agent sessions are headless; clux bridges them to your tmux status bar)

## Animated busy glyph

The clux session bar shows the glyph for a `busy` Claude in frames. The glyph
moves. You can thus see the difference between "working" and "hung". The
default is `- \ | /`, with one frame each `status-interval`.

To change the frames, set `@clux-agent-glyph-busy-frames`. **Use single
quotes.** tmux removes the backslash from a value in double quotes.

To keep a glyph that does not move, set `@clux-agent-glyph-busy` and do not set
`-frames`.

For the full option table and a moon-rotation example, read
`plugins/clux/skills/configuring-tmux/SKILL.md`, §3.7.

## throttle.sh — memoize a slow status-line job

tmux runs every `#()` job on the status line again at each redraw. It does not
run only the segment that changed. Thus a smaller `status-interval` (read
above) also costs more for your own jobs, not only for the clux job.

`throttle.sh` keeps the output of a job. It runs the command again only after N
seconds:

```bash
#(~/.config/clux/scripts/throttle.sh 10 ~/.config/tmux/scripts/git.sh "#{pane_current_path}")
```

clux supplies this tool. Use it if you want it. `/clux:setup` does not change your `#()` jobs.

## Troubleshooting

### Hooks not triggering

**Symptom:** Prompts submitted but window doesn't rename / notifications don't appear.

**Solution:** Run validation inside Claude Code:
```
/clux:validate
```

Then run `/clux:setup` to repair what it reports.

### Plugin path issues

Claude Code automatically sets `${CLAUDE_PLUGIN_ROOT}` when executing hooks. If you see path-related errors:

1. Verify plugin is installed: `ls ~/.claude/plugins/cache/*/clux/`
2. Check hooks.json: `cat ~/.claude/plugins/cache/*/clux/*/hooks/hooks.json`
3. For TPM installations, ensure hooks point to `~/.tmux/plugins/clux/`

### Window names not updating

clux uses tmux's `automatic-rename` with `#{pane_title}` — Claude Code sets the pane title via OSC escape sequences as it works. If window names stay static:

1. Ensure `automatic-rename` is on: `tmux show-option -g automatic-rename`
2. Ensure format is set: `tmux show-option -g automatic-rename-format` (should show `#{pane_title}`)
3. Check that no other plugin or config overrides `automatic-rename off`

### Notifications disappear immediately

**Cause:** Auto-dismiss triggered when notification appears in current window.

**Solution:** Jump to notification first using `N` (or configured key) before dismissing.


## Upgrade (/clux:upgrade)

Run `/clux:upgrade` after a plugin update. It does these steps:

1. It compares the installed version with the latest version of the marketplace. When a newer version is available, it gives the update commands and stops:
   ```
   claude plugin marketplace update <marketplace>
   claude plugin update clux@<marketplace>
   ```
   Restart Claude Code, then run `/clux:upgrade` again.
2. It reads the answers of the last `/clux:setup` from `~/.config/clux/clux.tmux.conf`.
3. It backs up that file, deploys the scripts, and writes the file again with the new version.
4. It verifies the file on a throwaway tmux server and reloads tmux. When a step fails, the backup goes back in place.

It asks a question only when the old file has no value for a required answer. It does not change your tmux.conf or `~/.claude/settings.json`. For those changes, run `/clux:setup`.

## Mirror mode (/clux:follow)

Mirror mode is for two or more terminals that are attached to the same tmux server, for example two computers that connect to one remote machine with SSH. tmux moves only the terminal in which you change session. With mirror mode on, the other terminals go to the same session, so all of them show the same screen.

| Command | Result |
|---------|--------|
| `/clux:follow` | Shows the state, the sessions and the attached clients, then asks |
| `/clux:follow on` | Starts mirror mode |
| `/clux:follow off` | Stops mirror mode |
| `/clux:follow status` | Shows the state, the sessions and the clients |

You can also run the script with no Claude: `~/.config/clux/scripts/session-follow.sh on`.

- **There is no leader.** A session change in any terminal moves all the others.
- **`on` brings the terminals together.** If they show different sessions, they go to the session of the terminal that you used last.
- **A terminal that attaches moves the others.** tmux reports an attach as a session change. If you attach to session `x`, the other terminals go to `x`.
- **The state is not saved.** Mirror mode is a tmux hook, `client-session-changed[92]`. A new tmux server starts with mirror mode off. To start it with the server, add this line to your `tmux.conf` after the clux lines: `run-shell "~/.config/clux/scripts/session-follow.sh on"`.
- **If the script goes away, mirror mode stops.** The hook holds the path of the script that ran `on`. If that file is removed (a plugin update can do this when the hook was set from the plugin folder), the hook removes itself at the next session change and tmux shows a message. Run `/clux:follow on` again.
- **Terminals of different sizes.** tmux uses the size of the terminal that you used last (`window-size latest`, the tmux default). The other terminal shows the window cut or with an empty area.
- **All clients follow**, also control-mode clients such as iTerm2 `tmux -CC`.

## Companion terminal (clux:terminal)

The `clux:terminal` skill gives Claude one tmux pane that you can see. Claude runs commands in it, and the pane shell keeps its directory and its exported variables from one command to the next.

The companion needs `perl` for its locks and for the start time of a process (macOS and most Linux systems have it). Without perl, `terminal.sh` gives exit code 2 and `clux terminal needs perl`. `/clux:validate` gives a `WARN` when perl is missing.

From 5.0.0, the companion needs Clef, a decision model that you run. Clef examines each command before it runs, each line that Claude sends with Enter, the prompt in the pane, and all pane text that goes back to Claude:

- A dangerous command runs only after you type `y` in the pane.
- A line with a secret goes back to Claude as `[held by clef: secret]`. The raw text stays in the pane.
- A block that Clef found a secret in, and could not examine line by line in its time limit, goes back as `[held by clef: secret, <k> lines]`.
- Text that Clef cannot examine in its time limit goes back as `[held by clef: not_examined, <k> lines]`.
- When Clef does not answer, the companion stops with exit code 6 and sends no pane text to Claude. The next verb tries again: `open` is not necessary.
- Each command and each line that Claude ends at the companion prompt runs in a subshell. Only the directory and the exported variables persist. A command that Clef passed can still write any file of your user; Clef is the only check before it runs.

clux does not install, start or stop a model. You run one Clef server and name it with `CLUX_CLEF_URL`. On a Mac with Apple Silicon:

```bash
hf download mlx-community/clef-4bit --revision b973b6f405d02f8e9b83208c7e82ddf43a742eb6 --local-dir ~/models/clef-4bit
python ~/models/clef-4bit/clef_mlx.py serve --model ~/models/clef-4bit --host <tailscale-address> --port 8765 --no-truncate --quiet
```

Then, on each machine that uses that server, give that name or the Tailscale address:

```bash
export CLUX_CLEF_URL=http://mac-studio.<tailnet>.ts.net:8765
```

- Clef 27B (`mlx-community/clef-4bit`) needs about 16 GB of memory and 16.3 GB of disk. The server runs one request at a time; other requests wait.
- `clef_mlx.py serve` has no key check. Each device on your tailnet that the Tailscale ACL lets reach the port can send requests. It cannot read the requests of other devices. Limit the port with the ACL.
- `clef_mlx.py` is code from the model repository. Read it before the first run.
- `<tailscale-address>` is the `100.x.y.z` address of that machine (`tailscale ip -4`). With that host, a process on the machine itself uses the same tailnet URL too, not `127.0.0.1`.
- A `.ts.net` name goes through the resolver of that machine before each verb; give the Tailscale address in `CLUX_CLEF_URL` instead of the name to skip that lookup.
- `CLUX_CLEF_URL` must use `http` and name a loopback host (`127.0.0.1`, `localhost`, `::1`), a Tailscale address (`100.64.0.0/10` or `fd7a:115c:a1e0::/48`) or a `.ts.net` name that resolves only to Tailscale addresses. clux refuses each other host, so terminal text does not go out of your tailnet. The tailnet traffic is encrypted by Tailscale.
- When a server with a key is in front of Clef (for example `llama-server --api-key`, or a proxy), set `CLUX_CLEF_KEY`. clux sends it as `Authorization: Bearer <key>`.
- `CLUX_CLEF_PYTHON` names the Python of the client. It needs python3 3.10 or later and no other package.
- `<plugin>/scripts/terminal.sh clef status` prints the URL, whether a key is set, the kind of the host and whether the server answers.
- A companion of 4.x has no Clef server: use `close`, then `open`. The venv of 4.x, `~/.local/share/clux/laya`, is not used any more; you can delete it.

The policies are in `plugins/clux/config/clef/`. There is no user copy: a command in the companion can write the files of the user, so a user copy could turn off the checks.

### Background sessions

From 4.1.0, the companion also operates in a Claude Code session with no tmux pane, for example a `claude --bg` session or a session that a `claude agents` dashboard starts:

- `open` opens a new window, `clux-terminal <id>`, in the tmux session of the dashboard, on your default tmux server. `<id>` is the first 8 characters of the session ID. The output has a `window=<session>:<index>` line.
- With no dashboard, or with `--socket`, `open` opens the companion on a private tmux server. The output has an `attach=` line, and an `attach_in_tmux=` line to use inside tmux.
- The `SessionStart` hook writes `CLUX_SESSION_ID` to the environment of the session. The companion uses it, else `CLAUDE_CODE_SESSION_ID`, and the session process `CLAUDE_PID`.
- A watchdog process closes the companion when the session process ends, also after a crash. The `SessionEnd` hook closes it at the end of the session and at `/clear`.
- The companion pane holds a mark. After a restart of the tmux server, a verb that does not find the mark gives exit code 4 and types nothing.
- clux finds only a dashboard on the default tmux server. A dashboard on another server (`tmux -L name`) gives a private server.

