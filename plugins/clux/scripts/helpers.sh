#!/usr/bin/env bash

# Shared utilities for clux plugin

# shellcheck source=./path.sh
# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/path.sh"

get_tmux_option() {
    local option="$1"
    local default_value="$2"
    local value
    value=$(tmux show-option -gqv "$option")
    echo "${value:-$default_value}"
}

# Configuration defaults
NOTIFY_FILE=$(get_tmux_option "@claude-notify-file" "$HOME/.config/tmux/claude_notification")
# This is the base path. A caller adds the server name with
# notify_file_for_server (path.sh) once it knows the server.
NOTIFY_BG=$(get_tmux_option "@claude-notify-bg" "#EBCB8B")
NOTIFY_FG=$(get_tmux_option "@claude-notify-fg" "#2E3440")
NOTIFY_JUMP_KEY=$(get_tmux_option "@claude-notify-jump" "m")
NOTIFY_DISMISS_KEY=$(get_tmux_option "@claude-notify-dismiss" '`')


# Map a Claude hook event (and, for Notification, its notification_type) to
# the clux notification TYPE that names its @claude-notify-<type>-* options.
#
#   map_event_to_type <hook_event_name> [<notification_type>] [<message>]
#
# THE RULE: a notification is for an event that can need the user. The session
# is blocked, or stopped, until the user acts. All other events only change
# the marks in the bar (agent-state.sh). /clux:setup §3.6 asks about the three
# types that obey the rule:
#   notification  Claude needs you — permission_prompt, idle_prompt,
#                 agent_needs_input, an MCP elicitation dialog, a teammate
#                 that waits for a permission (worker_permission_prompt), a
#                 sign-in that was not saved (auth_storage_failure), or a
#                 Notification whose payload carries no type at all (the
#                 grep fallback in notify-tmux.sh cannot read one)
#   failure       the turn ended on an API error (StopFailure), or the
#                 dashboard says that a background agent failed
#                 (agent_completed with the message "<label> failed")
#   quota         Claude paused on a usage quota and does not resume by
#                 itself (quota_auto_resume_stale, _disabled)
#
# Four more types do not obey the rule. Setup does not ask about them and
# their defaults are off. Each keeps its @claude-notify-<type>-* options, so
# an install that set one keeps its behaviour:
#   stop          Claude finished — the Stop event, and agent_completed with
#                 the message "<label> finished"
#   teammate      an agent-team teammate went idle (TeammateIdle)
#   prompt        the user submitted a prompt
#   sessionend    the session ended
#
# Prints NOTHING for a Notification sub-type clux ignores (auth_success,
# elicitation_complete, elicitation_response, quota_auto_resume_fired — Claude
# resumed by itself, …). A caller must treat an empty type as "do nothing at
# all" — 3.7.0 played the notification sound on every Notification before it
# checked the sub-type, which is the fault this empty return exists to end.
#
# The sub-type table must match the needs-you branch of agent-state.sh.
map_event_to_type() {
    case "$1" in
        Stop) echo "stop" ;;
        StopFailure) echo "failure" ;;
        TeammateIdle) echo "teammate" ;;
        UserPromptSubmit) echo "prompt" ;;
        SessionEnd) echo "sessionend" ;;
        Notification)
            case "${2:-}" in
                ''|permission_prompt|idle_prompt|agent_needs_input|elicitation_dialog|elicitation_url_dialog|worker_permission_prompt|auth_storage_failure)
                    echo "notification" ;;
                agent_completed)
                    # Claude Code writes "<label> failed" or "<label> finished".
                    # Only the END of the message decides: a label can hold
                    # the word "failed".
                    case "${3:-}" in
                        *' failed') echo "failure" ;;
                        *)          echo "stop" ;;
                    esac
                    ;;
                quota_auto_resume_stale|quota_auto_resume_disabled) echo "quota" ;;
                *) echo "" ;;
            esac
            ;;
        *) echo "$1" ;;
    esac
}

# Detect an available audio player for the current OS.
# Echoes the player command name (e.g. "afplay", "paplay") or empty string.
detect_sound_player() {
    if [[ "$OSTYPE" == darwin* ]]; then
        command -v afplay &>/dev/null && { echo "afplay"; return; }
    else
        for p in paplay pw-play aplay play ffplay; do
            command -v "$p" &>/dev/null && { echo "$p"; return; }
        done
    fi
    echo ""
}

# Per-notification config defaults
# Falls back to old @claude-notify-sound for backward compatibility
# Default to "off" when no usable audio player is available on this system,
# so fresh installs (e.g. Linux without PulseAudio) don't attempt playback.
_get_notification_default_sound() {
    if [ -z "$(detect_sound_player)" ]; then
        echo "off"
        return
    fi
    case "$1" in
        notification|failure|quota) echo "on" ;;
        *) echo "off" ;;
    esac
}

# Visual defaults: ON for the three events that can need the user — Claude
# needs you, Claude stopped on an error, Claude paused on quota. OFF for the
# ones that need no action (stop, prompt, teammate, sessionend).
# /clux:setup §3.6 asks about the first three only.
_get_notification_default_visual() {
    case "$1" in
        notification|failure|quota) echo "on" ;;
        *) echo "off" ;;
    esac
}

_get_notification_default_sound_file() {
    if [[ "$OSTYPE" == darwin* ]]; then
        case "$1" in
            prompt) echo "/System/Library/Sounds/Pop.aiff" ;;
            *) echo "/System/Library/Sounds/Blow.aiff" ;;
        esac
    else
        # Linux: use freedesktop sound theme if available
        local base="/usr/share/sounds/freedesktop/stereo"
        case "$1" in
            prompt) echo "$base/message.oga" ;;
            *) echo "$base/complete.oga" ;;
        esac
    fi
}

get_notification_sound_enabled() {
    local type="$1"
    local val
    val=$(get_tmux_option "@claude-notify-${type}-sound" "")
    if [ -n "$val" ]; then
        echo "$val"
        return
    fi
    # Backward compat: fall back to global @claude-notify-sound
    local global
    global=$(get_tmux_option "@claude-notify-sound" "")
    if [ -n "$global" ]; then
        echo "$global"
        return
    fi
    _get_notification_default_sound "$type"
}

get_notification_sound_file() {
    local type="$1"
    get_tmux_option "@claude-notify-${type}-sound-file" "$(_get_notification_default_sound_file "$type")"
}

get_notification_visual_enabled() {
    local type="$1"
    local val
    val=$(get_tmux_option "@claude-notify-${type}-visual" "")
    if [ -n "$val" ]; then
        echo "$val"
        return
    fi
    _get_notification_default_visual "$type"
}

LOCKDIR="${NOTIFY_FILE}.lock"

acquire_lock() {
    local lockfile="${NOTIFY_FILE}.flock"
    if command -v flock &>/dev/null; then
        exec 9>"$lockfile"
        flock -w 5 9
    else
        local attempts=0
        while ! mkdir "$LOCKDIR" 2>/dev/null; do
            attempts=$((attempts + 1))
            if [ "$attempts" -ge 50 ]; then
                # Stale lock — force remove
                rm -rf "$LOCKDIR"
                mkdir "$LOCKDIR" 2>/dev/null
                return
            fi
            sleep 0.1
        done
    fi
}

release_lock() {
    if command -v flock &>/dev/null; then
        exec 9>&-
    else
        rm -rf "$LOCKDIR"
    fi
}

# Re-derive LOCKDIR from the current $NOTIFY_FILE value.
# Call this after resolve_notify_file() overrides NOTIFY_FILE in the agent path.
recompute_lock_target() {
    LOCKDIR="${NOTIFY_FILE}.lock"
}

# Remove all queue entries whose id field matches |||agent:<session_id> followed
# by either the new @@-segment delimiter (agent:SID@@TMUXSID:WID:PID@@CWD) or
# end-of-line (legacy agent:SID). The ([@]{2}|$) boundary clears BOTH formats for
# a session while never over-matching a longer id (e.g. abc-123 must not clear
# abc-123-extra — validated by prototype P4).
# Skips silently when $1 is empty (prevents matching everything) or when the queue
# file does not exist yet.
# NOTE: mv runs UNCONDITIONALLY after a successful filter (no `&& mv`). grep -v exits 1
# when every line matches (queue becomes empty) — gating mv on grep's exit would leave
# the stale file in place, silently failing to remove the last/only matching entries.
_agent_remove_entry() {
    [ -z "$1" ] && return 0
    [ -f "$NOTIFY_FILE" ] || return 0
    acquire_lock
    grep -v -E "[|][|][|]agent:${1}([@]{2}|$)" "$NOTIFY_FILE" > "${NOTIFY_FILE}.tmp"
    mv "${NOTIFY_FILE}.tmp" "$NOTIFY_FILE"
    release_lock
}

# @clux-agent-* option getters (reader/jump side — hardcoded defaults per spec §5).
get_agent_visual_enabled()  { get_tmux_option "@clux-agent-visual"  "on"; }
get_agent_desktop_enabled() { get_tmux_option "@clux-agent-desktop" "on"; }
get_agent_sound_enabled()   { get_tmux_option "@clux-agent-sound"   "on"; }
get_agent_osc_code()        { get_tmux_option "@clux-agent-osc"     "9"; }
get_agent_marker()          { get_tmux_option "@clux-agent-marker"  "⚡"; }
get_agent_window()          { get_tmux_option "@clux-agent-window"  "agents"; }
# Key sent to the agents pane right after landing, to force the `claude agents`
# TUI back to its main list (in case it was showing a single sub-agent). Empty
# string disables the keystroke. Default "Left" — the TUI's back navigation.
get_agent_nav_key()         { get_tmux_option "@clux-agent-nav-key" "Left"; }

# Agent-state bar glyphs — plain ASCII, one column each, so the width is
# guaranteed in every terminal and every font: the bar reserves one column and
# a two-column glyph would reflow it. There is deliberately NO
# @clux-agent-glyph-idle option: get_tmux_option() is `echo "${value:-$default}"`
# inside a command substitution, so a value of a single space is stripped to
# empty and silently falls back to the default — a space-valued option can
# never be honoured. The idle column is a literal space emitted by the renderer.
#
# get_agent_glyph_busy() also honours CLUX_AGENT_GLYPH_BUSY (animated busy
# glyph, 2026-08-23 design). This is how session-bar-refresh.sh drives ANY
# renderer built on this getter to draw the sentinel without ever writing the
# user-owned @clux-agent-glyph-busy option (invariant: clux never writes a
# setting it does not own). session-list.sh does not call this getter — it is
# the hot path and deliberately does not source helpers.sh — so it applies the
# same override to its own field directly; see session-list.sh. The `:-` is
# load-bearing: callers run under `set -u`.
get_agent_glyph_busy() {
    if [ -n "${CLUX_AGENT_GLYPH_BUSY:-}" ]; then
        printf '%s\n' "$CLUX_AGENT_GLYPH_BUSY"
        return
    fi
    get_tmux_option "@clux-agent-glyph-busy" "*"
}
get_agent_glyph_needs()     { get_tmux_option "@clux-agent-glyph-needs" "!"; }
get_agent_glyph_done()      { get_tmux_option "@clux-agent-glyph-done"  "v"; }
# `failed` (3.8.0): the turn ended on an API error (StopFailure) — rate limit,
# overloaded, billing, auth. Same one-column rule as the three above.
get_agent_glyph_fail()      { get_tmux_option "@clux-agent-glyph-fail"  "x"; }

# get_agent_glyph_busy_frames() — the frames the busy glyph cycles through,
# one per status-interval (animated busy glyph, 2026-08-23 design). Read
# WITHOUT get_tmux_option(): that helper's body is `echo "${value:-$default}"`,
# and this option's own default contains a backslash — under `shopt -s
# xpg_echo` (or a /bin/sh-ish echo) that echo eats it and the four-frame
# default silently becomes three. Default is single-quoted, ASCII, one column
# each — same invariant as the glyphs above.
#
# @clux-agent-glyph-busy-frames unset falls back to @clux-agent-glyph-busy's
# OWN raw tmux value, not through get_agent_glyph_busy() (which would also
# apply CLUX_AGENT_GLYPH_BUSY — the sentinel override belongs to
# session-bar-refresh.sh's substitution path, not to this default lookup).
# That is what makes "set @clux-agent-glyph-busy alone and leave -frames
# unset" keep the glyph static: a user who customised only the single glyph
# gets that one glyph as a one-frame list, never the shipped four-frame
# rotation. Only when BOTH options are genuinely unset does the shipped
# default take over.
get_agent_glyph_busy_frames() {
    local frames_raw busy_raw
    frames_raw=$(tmux show-option -gqv "@clux-agent-glyph-busy-frames" 2>/dev/null)
    if [ -n "$frames_raw" ]; then
        printf '%s\n' "$frames_raw"
        return
    fi
    busy_raw=$(tmux show-option -gqv "@clux-agent-glyph-busy" 2>/dev/null)
    if [ -n "$busy_raw" ]; then
        printf '%s\n' "$busy_raw"
        return
    fi
    printf '%s\n' '- \ | /'
}

# get_agent_frame <index> — for agent-bar.sh ONLY. session-bar-refresh.sh must
# NOT call this: it is the hot path and does not source helpers.sh (repo
# invariant), so it carries its own copy of this exact parsing logic inline.
# The two copies are pinned together by the cross-check test in
# test/session-bar-refresh.bats — if you change the rule here, change it
# there too.
#
# Prints the frame at <index> mod the frame count, with every '#' doubled so
# it can be substituted into a finished bar string without injecting a style
# (session-list.sh's esc() does the same for session/window names). Falls
# back to the single busy glyph when the frame list is empty after parsing,
# and to '*' past that — the sentinel must never be what a caller sees, and
# neither must an empty column.
get_agent_frame() {
    local idx="${1:-0}" raw f n
    local frames
    raw=$(get_agent_glyph_busy_frames)
    IFS=' ' read -r -a frames <<< "$raw"      # -r: a bare `read -a` eats the backslash a second time
    n=${#frames[@]}
    if [ "$n" -eq 0 ]; then
        frames=( "$(get_agent_glyph_busy)" ); n=1
    fi
    case "$idx" in ''|*[!0-9]*) idx=0 ;; esac
    idx=$(( 10#$idx ))   # base ten: a leading zero must not read as octal
    f="${frames[$(( idx % n ))]}"
    [ -n "$f" ] || f='*'
    printf '%s' "${f//#/##}"
}

# Agent-state bar colours — foreground only. Every bar default is a colour of
# the Nord palette (nordtheme.com), so the bar looks the same on each machine:
# a named colour such as `cyan` takes the colours of the terminal, and the bar
# is then not Nord. tmux maps a hex value to the nearest colour on a terminal
# with fewer colours. session-list.sh states the same values for its hot path
# (test/nord-palette.bats holds the two together). Deliberately NOT wired
# to CLUX_NOTIFY_BG/CLUX_NOTIFY_FG or @claude-notify-bg/@claude-notify-fg: those
# env vars are set only by claude-notify.tmux, so on a non-tpm install they are
# absent and show-notification.sh falls back to its own values — inheriting
# that would make these colours silently depend on the install method. No
# background is set — a background would paint a one-column block and fight
# every theme.
get_agent_busy_color()      { get_tmux_option "@clux-agent-busy-color"  "#88C0D0"; }
get_agent_needs_color()     { get_tmux_option "@clux-agent-needs-color" "#EBCB8B,bold"; }
get_agent_done_color()      { get_tmux_option "@clux-agent-done-color"  "#A3BE8C"; }
get_agent_fail_color()      { get_tmux_option "@clux-agent-fail-color"  "#BF616A"; }

# --- Popup styling ----------------------------------------------------------
#
# The prefix + A popup reuses the SAME style options the session bar draws
# with, so its chip matches the session chip on the bar without the user
# setting anything twice. Defaults are copied from session-list.sh, which
# states them as literals for its hot path; if one moves, both move.
get_bar_name_attached_style() { get_tmux_option "@clux-bar-name-attached-style" "bg=#B48EAD,fg=#2E3440,bold"; }
get_bar_bracket_style()       { get_tmux_option "@clux-bar-bracket-style"       "fg=#B48EAD"; }
get_bar_separator_style()     { get_tmux_option "@clux-bar-separator-style"     "fg=#4C566A"; }
# The rows of the prefix + A list. A light gray, so the letters the typed text
# matches (drawn in the terminal's own colour, bold) stand out.
get_workspace_text_color()    { get_tmux_option "@clux-workspace-text-color"    "#7B88A1"; }

# clux_ansi <tmux-style> — translate one tmux style string into an ANSI escape
# sequence, so a popup (a real terminal, not a tmux format string) can draw in
# the colours the bar was configured with. tmux expands `#[...]` itself; a
# popup runs a shell, and a shell must emit the escapes.
#
# Accepts what a tmux style accepts and this needs: `fg=` and `bg=` prefixes,
# `#RRGGBB`, `colourN` / `colorN` / a bare number, the eight base names and
# their `bright` variants, `default`, and the attributes bold / dim / italics /
# underscore / reverse. A term it does not understand is SKIPPED rather than
# guessed at — a wrong colour is noise, but a stray escape fragment printed
# into the popup is a broken screen.
#
# Prints nothing for an empty style, so `$(clux_ansi "")` is a safe no-op.
clux_ansi() {
    local spec="$1" part key val out=""
    [ -n "$spec" ] || return 0
    local IFS=,
    # `$spec` is split on commas UNQUOTED, which also exposes it to pathname
    # expansion: a style value holding `*` would otherwise be replaced by
    # whatever happens to sit in the popup's working directory. Globbing is off
    # for the loop and restored right after it.
    local _reset_glob=""
    case "$-" in *f*) ;; *) _reset_glob=1; set -f ;; esac
    for part in $spec; do
        # Trim surrounding whitespace without spawning anything.
        part="${part#"${part%%[![:space:]]*}"}"
        part="${part%"${part##*[![:space:]]}"}"
        [ -n "$part" ] || continue
        case "$part" in
            bold)                 out="${out};1" ; continue ;;
            dim)                  out="${out};2" ; continue ;;
            italics|italic)       out="${out};3" ; continue ;;
            underscore|underline) out="${out};4" ; continue ;;
            reverse)              out="${out};7" ; continue ;;
        esac
        case "$part" in
            fg=*) key='fg'; val="${part#fg=}" ;;
            bg=*) key='bg'; val="${part#bg=}" ;;
            *)    key='fg'; val="$part" ;;
        esac
        _clux_color "$key" "$val"
        out="${out}${_CLUX_SGR}"
    done
    [ -n "$_reset_glob" ] && set +f
    [ -n "$out" ] || return 0
    printf '\033[%sm' "${out#;}"
}

# _clux_color fg|bg TERM — read one term of a tmux style as a colour. This is
# the one place that knows which terms are colours, for clux_ansi and for
# clux_fzf_color: with two copies, one style can give two colours. It prints
# nothing (a $( ) for each term costs one process) and sets:
#
#   _CLUX_SGR  the ANSI form, for fg or bg, with a leading ";"
#   _CLUX_FZF  the form that fzf's --color takes: -1, #rrggbb, 0-255 or a
#              name. tmux spells the bright names `brightblack`, and fzf
#              spells them `bright-black`.
#
# Both are empty when TERM is not a colour (an attribute such as blink, `us=`,
# a word that this does not know). The caller then skips the term.
_clux_color() {
    local base idx val="$2"
    _CLUX_SGR=""
    _CLUX_FZF=""
    [ "$1" = "bg" ] && base=40 || base=30
    case "$val" in
        default)
            _CLUX_SGR=";$((base + 9))"
            _CLUX_FZF="-1"
            return 0 ;;
        # Six HEX digits, not six of anything: `\#??????` also matched
        # `#GGHHII`, and `$((16#GG))` then printed a bash arithmetic error on
        # stderr — straight onto the popup screen, which is the one failure
        # this whole function is written to avoid.
        \#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])
            _CLUX_SGR=";$((base + 8));2;$((16#${val:1:2}));$((16#${val:3:2}));$((16#${val:5:2}))"
            _CLUX_FZF="$val"
            return 0 ;;
    esac
    # `colourN`, `colorN` and a bare `N` are one case: strip the prefix tmux
    # allows, then let the single numeric test below emit the 256-colour form.
    case "$val" in
        colour*) val="${val#colour}" ;;
        color*)  val="${val#color}"  ;;
    esac
    case "$val" in
        ''|*[!0-9]*) ;;
        *)
            _CLUX_SGR=";$((base + 8));5;$val"
            # fzf stops with an error on a number over 255, so fzf gets the
            # terminal's own colour for it.
            _CLUX_FZF="-1"
            case "$val" in
                [0-9]|[0-9][0-9]|[0-9][0-9][0-9]) [ "$val" -le 255 ] && _CLUX_FZF="$val" ;;
            esac
            return 0 ;;
    esac
    case "$val" in
        black)   idx=0 ;; red)     idx=1 ;; green)  idx=2 ;; yellow)  idx=3 ;;
        blue)    idx=4 ;; magenta) idx=5 ;; cyan)   idx=6 ;; white)   idx=7 ;;
        brightblack)   idx=60 ;; brightred)     idx=61 ;;
        brightgreen)   idx=62 ;; brightyellow)  idx=63 ;;
        brightblue)    idx=64 ;; brightmagenta) idx=65 ;;
        brightcyan)    idx=66 ;; brightwhite)   idx=67 ;;
        *) return 0 ;;
    esac
    # The bright names carry idx 60-67 on purpose: base+60 is exactly where the
    # bright range starts for both foreground (90) and background (100).
    _CLUX_SGR=";$((base + idx))"
    case "$val" in
        bright*) _CLUX_FZF="bright-${val#bright}" ;;
        *)       _CLUX_FZF="$val" ;;
    esac
}

# clux_fzf_color <tmux-style> — the foreground of one tmux style in the form
# fzf's --color takes (see _clux_color), with `:bold` when the style is bold.
# A style with no colour that _clux_color knows gives `-1`, the terminal's
# own colour.
#
# Only the foreground: each fzf colour slot is one colour, and the prefix + A
# box uses these for text (prompt, pointer, rows), never for a fill.
clux_fzf_color() {
    local spec="$1" part val="-1" bold=""
    local IFS=,
    local _reset_glob=""
    case "$-" in *f*) ;; *) _reset_glob=1; set -f ;; esac
    for part in $spec; do
        part="${part#"${part%%[![:space:]]*}"}"
        part="${part%"${part##*[![:space:]]}"}"
        case "$part" in
            bold) bold=":bold" ;;
            # Only a colour sets the value. Each other term (bg=, us=, an
            # attribute such as blink or nobold) is skipped, as clux_ansi
            # skips it, so it cannot replace the colour.
            *) _clux_color fg "${part#fg=}"
               [ -n "$_CLUX_FZF" ] && val="$_CLUX_FZF" ;;
        esac
    done
    [ -n "$_reset_glob" ] && set +f
    printf '%s%s' "$val" "$bold"
}

# Resolve the agent session's display name — the name shown in the `claude agents`
# view. Source of truth: the latest "custom-title" entry in the session
# transcript, which is keyed by the hook's session_id for BOTH interactive
# (worktree) and background agent sessions (verified v2.1.150). This is more
# reliable than sessions-index.json (often absent) or the cwd basename (the
# folder, which the session name frequently does NOT match, e.g. a session named
# "sdlc-84-review" living in ".../avonrisk-sdlc").
#
#   $1 = session_id   $2 = cwd   $3 = transcript_path (may be empty)
#
# Falls back to the cwd basename when the session is unnamed or the transcript is
# unreadable. Pure stdout — no tmux IPC, no queue side effects.
resolve_agent_name() {
    local sid="$1" cwd="$2" transcript="$3"
    local tfile="" name="" line=""

    if [ -n "$transcript" ] && [ -f "$transcript" ]; then
        tfile="$transcript"
    elif [ -n "$sid" ] && [ -n "$cwd" ]; then
        # Claude encodes the project dir under ~/.claude/projects by replacing
        # every '/' and '.' in the cwd with '-'. Used only when the hook payload
        # omits transcript_path (some Notification shapes do).
        tfile="$HOME/.claude/projects/$(printf '%s' "$cwd" | sed 's#[/.]#-#g')/$sid.jsonl"
    fi

    if [ -n "$tfile" ] && [ -f "$tfile" ]; then
        # grep-filter first (cheap even on multi-MB transcripts), keep the most
        # recent rename, then parse that single line (jq if available, else sed).
        line=$(grep '"type":"custom-title"' "$tfile" 2>/dev/null | tail -1)
        if [ -n "$line" ]; then
            if command -v jq &>/dev/null; then
                name=$(printf '%s' "$line" | jq -r '.customTitle // empty' 2>/dev/null)
            else
                name=$(printf '%s' "$line" | sed -n 's/.*"customTitle":"\([^"]*\)".*/\1/p')
            fi
        fi
    fi

    [ -z "$name" ] && name=$(basename "$cwd" 2>/dev/null)
    printf '%s' "$name"
}

# _clux_canon_path() and resolve_agents_pane_by_cwd() moved to path.sh
# (sourced above): hooks/agent-state.sh needs the resolver but must not
# pay this file's source-time get_tmux_option calls.


# Navigate to the tmux pane that hosts the `claude agents` dashboard.
# Used by both jump-to-notification.sh and notification-picker.sh.
#
# Strategy (v3 — "detect the running pane"):
#   The agent view is a single `claude agents` TUI. The individual agent
#   sessions live INSIDE that TUI — there is no per-session tmux pane to land on
#   and no CLI to deep-link a session by id, so the jump target is the dashboard
#   pane itself; the user picks the session from there.
#
#   1. Primary — find the pane actually running `claude agents`, identified by
#      its #{pane_start_command} OR the title the TUI sets ("… · claude agents").
#      This is what the docs promise ("checks whether a claude agents pane is
#      already open") and is robust to window NAMING, which varies by host:
#      with automatic-rename off (or when launched in a project-named window)
#      the window is never named "agents", so the old v2 name match silently
#      missed it and every jump spawned a brand-new window — and the nav-key
#      nudge (existing-pane only) never fired. (Linux-vs-macOS divergence: macOS
#      happened to have a window literally named "agents"; Linux did not.)
#   2. Fallback — legacy window-name convention (@clux-agent-window, default
#      "agents") for setups that still rely on it.
#   3. If neither matches, open the dashboard in a new window of that name.
# agent_jump [target] [cwd]
#   target = "SID WID PID" tmux coords embedded in the queue entry (may be empty)
#   cwd    = the agent session cwd, for self-healing re-resolution (may be empty)
#
# Multi-session routing (spec §2.6):
#   FAST-PATH  — if target is non-empty AND the embedded pane id STILL exists,
#                route straight to it.
#   RE-RESOLVE — else if cwd is non-empty, resolve the owning dashboard pane by
#                process-based longest-prefix match and route there.
#   FALLBACK   — else (no args, or both miss) drop through to the v3 body:
#                detect a `claude agents` pane, else open one in a new window.
agent_jump() {
    local _target="$1" _cwd="$2"
    local wname match="" nav_key sess_id win_id pane_id
    wname=$(get_agent_window)
    nav_key=$(get_agent_nav_key)

    # FAST-PATH: honour the embedded pane id if it STILL exists. Dashboards are
    # no longer identified by window name (they live in per-project windows), so
    # the gate is bare existence. tmux pane ids (%N) increase monotonically and
    # are not reused within a server's lifetime, so a surviving id is the same
    # pane it was at ping time; any miss falls through to the cwd re-resolve.
    if [ -n "$_target" ]; then
        local _t_sid _t_wid _t_pid _probe
        read -r _t_sid _t_wid _t_pid <<< "$_target"
        if [ -n "$_t_pid" ]; then
            _probe=$(tmux list-panes -a -F '#{pane_id}' 2>/dev/null \
                       | grep -Fx "$_t_pid")
            if [ -n "$_probe" ]; then
                tmux switch-client -t "$_t_sid" 2>/dev/null
                tmux select-window -t "$_t_wid" 2>/dev/null
                [ -n "$nav_key" ] && tmux send-keys -t "$_t_pid" "$nav_key" 2>/dev/null
                return 0
            fi
        fi
    fi

    # RE-RESOLVE: self-heal by longest-prefix cwd match against live agents panes.
    if [ -n "$_cwd" ]; then
        local _coords _r_sid _r_wid _r_pid
        _coords=$(resolve_agents_pane_by_cwd "$_cwd")
        if [ -n "$_coords" ]; then
            read -r _r_sid _r_wid _r_pid <<< "$_coords"
            tmux switch-client -t "$_r_sid" 2>/dev/null
            tmux select-window -t "$_r_wid" 2>/dev/null
            [ -n "$nav_key" ] && tmux send-keys -t "${_r_pid:-$_r_wid}" "$nav_key" 2>/dev/null
            return 0
        fi
        # MISS with a known cwd. Deliberately do NOT fall through to the
        # server-wide `head -1` guess below: with more than one dashboard open
        # it lands on an arbitrary project, which is indistinguishable from a
        # correct jump until you have already typed into it. A reported no-op is
        # recoverable; a silent teleport is not. No-arg callers (empty $_cwd)
        # still reach the fallback, where guessing is the only option.
        tmux display-message "clux: no agents view for ${_cwd##*/}" 2>/dev/null
        return 0
    fi

    # FALLBACK (v3, unchanged) — reached by no-arg callers and both miss paths.
    # Primary: the pane whose start-command or title says "claude agents".
    match=$(tmux list-panes -a \
              -f '#{||:#{m:*claude agents*,#{pane_start_command}},#{m:*claude agents*,#{pane_title}}}' \
              -F '#{session_id} #{window_id} #{pane_id}' 2>/dev/null | head -1)

    # Fallback: legacy window-name convention.
    if [ -z "$match" ]; then
        match=$(tmux list-windows -a -f "#{==:#{window_name},$wname}" \
                  -F '#{session_id} #{window_id} #{pane_id}' 2>/dev/null | head -1)
    fi

    if [ -n "$match" ]; then
        read -r sess_id win_id pane_id <<< "$match"
        tmux switch-client -t "$sess_id" 2>/dev/null
        tmux select-window -t "$win_id" 2>/dev/null
        # Nudge the agents TUI back to its main list. send-keys writes straight
        # to the pane's input, independent of client focus, so this lands even
        # if switch-client hasn't fully settled. Target the specific pane so the
        # key lands in multi-pane windows. Only on an existing dashboard — a
        # freshly launched `claude agents` (else branch) is already on main.
        [ -n "$nav_key" ] && tmux send-keys -t "${pane_id:-$win_id}" "$nav_key" 2>/dev/null
    else
        tmux new-window -n "$wname" "claude agents" 2>/dev/null
    fi
}

