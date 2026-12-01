#!/usr/bin/env bash

# Claude hook bridge — writes notifications to queue file
# Called by Claude Code hooks on Stop, StopFailure, Notification,
# TeammateIdle, UserPromptSubmit and SessionEnd events.
#
# Every event maps to ONE clux notification type (map_event_to_type in
# helpers.sh), and that type names the @claude-notify-<type>-visual /
# -sound options that decide what happens. The interactive path (a Claude in
# a tmux pane) and the agent path (a detached `claude agents` session) read
# the SAME options, so one answer in /clux:setup §3.6 governs both.

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$CURRENT_DIR/../scripts/helpers.sh"

# Extract message from JSON stdin or argument
if [ -t 0 ]; then
    MESSAGE="$1"
    EVENT=""
    SESSION_ID=""
    NOTIFICATION_TYPE=""
    CWD=""
    TRANSCRIPT_PATH=""
    ERROR_TYPE=""
    TEAMMATE=""
else
    INPUT=$(cat)
    # Fallback parser for a payload jq cannot read (raw control bytes in the
    # message) or a machine without jq. Compact JSON, string fields only.
    _grep_field() {
        echo "$INPUT" | grep -o "\"$1\":\"[^\"]*\"" | sed "s/\"$1\":\"\\(.*\\)\"/\\1/" 2>/dev/null
    }
    EVENT=""
    if command -v jq &>/dev/null; then
        # One jq pass for every field except the free-text message, which may
        # carry newlines — the eight forks of 3.8.0 become two. jq prints one
        # field per line (`,` at top level), read in that same order below. A
        # per-line `IFS= read` keeps an empty field as an empty line; a
        # separator-joined read would either collapse empties (whitespace IFS)
        # or mis-split a UTF-8 cwd (byte IFS). An empty EVENT means jq could
        # not parse the payload (raw control bytes); the grep fallback then
        # re-reads every field.
        {
            IFS= read -r EVENT
            IFS= read -r SESSION_ID
            IFS= read -r NOTIFICATION_TYPE
            IFS= read -r CWD
            IFS= read -r TRANSCRIPT_PATH
            IFS= read -r ERROR_TYPE
            IFS= read -r TEAMMATE
        } < <(echo "$INPUT" | jq -r '
            .hook_event_name // "", .session_id // "", .notification_type // "",
            .cwd // "", .transcript_path // "", (.error // .error_type // ""),
            (.teammate_name // .teammate_id // "")' 2>/dev/null)
    fi
    if [ -n "$EVENT" ]; then
        MESSAGE=$(echo "$INPUT" | jq -r '.message // empty' 2>/dev/null)
    else
        MESSAGE=$(_grep_field message)
        EVENT=$(_grep_field hook_event_name)
        SESSION_ID=$(_grep_field session_id)
        NOTIFICATION_TYPE=$(_grep_field notification_type)
        CWD=$(_grep_field cwd)
        TRANSCRIPT_PATH=$(_grep_field transcript_path)
        # Claude Code sends the failure as .error, and only StopFailure has
        # it. .error_type is the name clux read before 5.6.0.
        ERROR_TYPE=""
        if [ "$EVENT" = "StopFailure" ]; then
            ERROR_TYPE=$(_grep_field error)
            [ -n "$ERROR_TYPE" ] || ERROR_TYPE=$(_grep_field error_type)
        fi
        # jq reads .teammate_name OR .teammate_id — the fallback must try both.
        TEAMMATE=$(_grep_field teammate_name)
        [ -n "$TEAMMATE" ] || TEAMMATE=$(_grep_field teammate_id)
    fi
fi

# Resolve the clux notification type. Empty means "a Notification sub-type
# clux ignores" (auth_success and friends): no sound, no entry, nothing. The
# message goes in too: it is the one thing that tells a failed background
# agent from a finished one (agent_completed).
TYPE=$(map_event_to_type "$EVENT" "$NOTIFICATION_TYPE" "$MESSAGE")
[ -n "$TYPE" ] || exit 0

# A repo can hide the notifications of some of its sessions: the rules in
# <main repo root>/.claude/clux-filters.local, which notify-filter.sh alone
# reads. The check comes before the sound, so a hidden notification makes no
# sound, no desktop banner, no queue line and no bell, on both paths. A repo
# with no filter file pays one git call; the name lookup runs only when the
# file has a valid rule, and the label below reuses it. Only exit 1 hides: a
# filter script that fails in another way must not hide every notification.
_FILTER="$CURRENT_DIR/../scripts/notify-filter.sh"
unset _FILTER_NAME
if [ -n "$CWD" ] && "$_FILTER" active "$CWD" 2>/dev/null; then
    _FILTER_NAME=$(resolve_agent_name "$SESSION_ID" "$CWD" "$TRANSCRIPT_PATH")
    "$_FILTER" check "$CWD" "$_FILTER_NAME"
    [ $? -eq 1 ] && exit 0
fi

# Default message based on event / type. The payload's own message wins when
# it has one, except for a failure — which always names its error type.
if [ "$TYPE" = "failure" ]; then
    # With an error type the message states it; with none, the payload's own
    # message stands, falling back to a generic word when that is empty too.
    if [ -n "$ERROR_TYPE" ] || [ -z "$MESSAGE" ]; then
        MESSAGE="Stopped: ${ERROR_TYPE:-error}"
    fi
elif [ -z "$MESSAGE" ]; then
    case "$TYPE" in
        stop)     MESSAGE="Task complete" ;;
        teammate) MESSAGE="Teammate idle${TEAMMATE:+: $TEAMMATE}" ;;
        quota)            MESSAGE="Paused on usage quota" ;;
        notification)     MESSAGE="Waiting for input" ;;
        prompt)           MESSAGE="Prompt submitted" ;;
        *)                MESSAGE="Notification" ;;
    esac
fi

# Play sound (independent of visual and tmux session — handled by notify-sound.sh)
"$CURRENT_DIR/../scripts/notify-sound.sh" "$TYPE" &

# ---------------------------------------------------------------------------
# Agent branch — runs when $TMUX is unset (detached Claude agent session).
# Must come AFTER the sound call above so sound fires in both paths.
# The interactive path below ([ -n "$TMUX" ] || exit 0) is unchanged.
# ---------------------------------------------------------------------------
_sanitize() { printf '%s' "$1" | tr -d '\000-\037\177'; }

_agent_handle_event() {
    # Clear-on-jump ONLY. UserPromptSubmit / SessionEnd fire autonomously in
    # the agent view (permission_mode=auto drives the loop on its own), so
    # clearing on them made notifications flash and vanish before the user
    # could act. An entry is removed only when the user jumps to it (the jump
    # and picker scripts call _agent_remove_entry). Here we ONLY ADD.
    #
    # Which types add, and their marker. The marker is the first thing on
    # the status line, so it says at a glance WHY the agent wants you.
    local MARKER
    case "$TYPE" in
        notification|teammate) MARKER="⚡" ;;
        stop)                  MARKER="✓" ;;
        failure)               MARKER="✗" ;;
        quota)                 MARKER="⏳" ;;
        *) return 0 ;;   # prompt, sessionend: never an entry on this path
    esac

    # The same per-type visual option the interactive path reads. `stop` is
    # off by default — 3.7.0 never queued a finished agent — so a user who
    # never ran /clux:setup §3.6 sees no change.
    [ "$(get_notification_visual_enabled "$TYPE")" != "off" ] || return 0

    # Display label = "<window name> / <session name>", where <session name> is
    # the name shown in the `claude agents` view (the transcript's
    # custom-title). The window name marks where the agents view lives and
    # distinguishes multiple waiting sessions; the human
    # message (e.g. "Claude needs your permission") goes to the desktop
    # banner instead. resolve_agent_name falls back to the cwd basename.
    #
    # For a failure, a quota pause or an idle teammate the message carries
    # the one fact the marker cannot (WHICH error, WHICH teammate), so it is
    # appended to the bar text too. needs-you and finished keep the short
    # 3.7.0 form — their marker already says everything.
    local NAME LABEL MSG TEXT PREFIX
    # Resolve the owning dashboard pane by longest-prefix cwd match so the
    # jump can fast-path straight to it. Runs detached (TMUX unset), so it
    # asks every live tmux server, and the server that holds the dashboard
    # owns the notification. When no server has a match it asks the default
    # socket alone, as before (prototype P1). When no dashboard / no tmux
    # server is reachable the resolver echoes empty cleanly → seg2 stays
    # empty (@@@@) and the jump side re-resolves by CWD at click time.
    local _coords seg2="" sid wid pid sock="" entry_id
    _coords=$(resolve_agents_pane_any_server "$CWD")
    if [ -n "$_coords" ]; then
        read -r sid wid pid sock <<< "$_coords"
        # From here every tmux call of this event goes to that server: the
        # window name below, and the server name that picks the queue.
        tmux() { command tmux -S "$sock" "$@"; }
    else
        _coords=$(resolve_agents_pane_by_cwd "$CWD")
        [ -n "$_coords" ] && read -r sid wid pid <<< "$_coords"
        sock=$(clux_default_socket)
        [ -S "$sock" ] || sock=""
    fi
    [ -n "$_coords" ] && seg2="${sid}:${wid}:${pid}"

    # The queue of the server that owns the notification (the default
    # server when no dashboard matched). The interactive path below finds
    # its queue from the tmux call it already makes.
    NOTIFY_FILE=$(resolve_notify_file "$([ -n "$sock" ] && clux_server_name "$sock")")
    recompute_lock_target
    # The prefix is the name of the window that holds the agents view, so
    # the label reads "plugins / pr-flow" and not "agents / pr-flow". When
    # no window is found, the prefix stays "agents".
    PREFIX=""
    [ -n "${wid:-}" ] && PREFIX=$(_sanitize "$(tmux display-message -p -t "$wid" '#{window_name}' 2>/dev/null)")
    [ -z "$PREFIX" ] && PREFIX="agents"
    NAME=$(_sanitize "${_FILTER_NAME-$(resolve_agent_name "$SESSION_ID" "$CWD" "$TRANSCRIPT_PATH")}")
    [ -z "$NAME" ] && NAME="agent"
    LABEL="$PREFIX / $NAME"
    MSG=$(_sanitize "${MESSAGE:-needs input}")
    case "$TYPE" in
        failure|quota|teammate) TEXT="$LABEL — $MSG" ;;
        *)                      TEXT="$LABEL" ;;
    esac
    # "|||" splits the bar text from the routing data, so the text must
    # never hold it. A window name or a message can, so squeeze each run of
    # "|" to one.
    TEXT=$(printf '%s' "$TEXT" | tr -s '|')

    # Desktop ping — osascript first, terminal-notifier fallback, else skip silently
    if command -v osascript &>/dev/null; then
        # The text goes in as argv, never into the script source: a window
        # name with a quote must not end the AppleScript string. The "--"
        # stops a message that starts with "-" from being read as an option.
        osascript -e 'on run argv' \
                  -e 'display notification (item 1 of argv) with title (item 2 of argv)' \
                  -e 'end run' -- "$MSG" "$LABEL" >/dev/null 2>&1 || true
    elif command -v terminal-notifier &>/dev/null; then
        terminal-notifier -message "$MSG" -title "$LABEL" >/dev/null 2>&1 || true
    fi

    # Routing data lives AFTER the ||| (three @@-segments: SID, tmux coords,
    # CWD) so the status-bar display text (before |||) is unchanged.
    entry_id="agent:${SESSION_ID}@@${seg2}@@${CWD}"

    # Dedup-on-add: remove any existing entry for this session, then append.
    # A finished entry replacing a needs-you one is correct — the finish
    # supersedes the question. _agent_remove_entry matches by seg1
    # (SESSION_ID) via the widened regex.
    _agent_remove_entry "$SESSION_ID"
    acquire_lock
    printf '%s %s|||%s\n' "$MARKER" "$TEXT" "$entry_id" >> "$NOTIFY_FILE"
    release_lock

    # Emit terminalSequence JSON on stdout (ONLY stdout output for agent path)
    # Escape sequences are in the FORMAT STRING; the label is the %s arg.
    # Decoded value: BEL ESC ]9;<label> BEL
    # The label is JSON-escaped: _sanitize already removed control
    # characters, so only backslash and double quote are left to escape.
    local JLABEL="${LABEL//\\/\\\\}"
    JLABEL="${JLABEL//\"/\\\"}"
    printf '{"terminalSequence":"\\u0007\\u001b]9;%s\\u0007"}\n' "$JLABEL"
    return 0
}

if [ -z "$TMUX" ]; then
    _agent_handle_event
    exit 0
fi

# Visual notifications require tmux session context
[ -n "$TMUX" ] || exit 0
_CLUX_MUTED="$(tmux show-option -gqv @clux_muted)"
[ "$_CLUX_MUTED" = "1" ] && exit 0

# Single tmux IPC call for the server name and all 4 identifiers. The name
# picks the queue of this server (notify_file_for_server, path.sh). It comes
# first, as in show-notification.sh: a window name can hold "|||", and then
# only the fields after it move, never the queue.
_TMUX_INFO="$(tmux display-message -t "$TMUX_PANE" -p "${CLUX_SERVER_NAME_FMT}|||#{session_name}|||#{window_name}|||#{session_id}|||#{window_id}")"
NOTIFY_FILE=$(notify_file_for_server "$NOTIFY_FILE" "${_TMUX_INFO%%|||*}"); _TMUX_INFO="${_TMUX_INFO#*|||}"
recompute_lock_target
SESSION="${_TMUX_INFO%%|||*}"; _TMUX_INFO="${_TMUX_INFO#*|||}"
WINDOW_NAME="${_TMUX_INFO%%|||*}"; _TMUX_INFO="${_TMUX_INFO#*|||}"
SESSION_ID="${_TMUX_INFO%%|||*}"
WINDOW_ID="${_TMUX_INFO#*|||}"

[ -n "$SESSION" ] && [ -n "$WINDOW_NAME" ] || exit 0

CONTEXT="$SESSION:$WINDOW_NAME"

# Check if visual notification is enabled for this type
VISUAL_ENABLED=$(get_notification_visual_enabled "$TYPE")

if [ "$VISUAL_ENABLED" != "off" ]; then
    acquire_lock

    # Skip duplicate for same session/window
    if [ -f "$NOTIFY_FILE" ] && grep -qF "$CONTEXT" "$NOTIFY_FILE"; then
        release_lock
    else
        echo "$CONTEXT $MESSAGE|||$SESSION_ID:$WINDOW_ID" >> "$NOTIFY_FILE"
        release_lock
        # Bell alert + refresh
        printf '\a'
        tmux refresh-client -S 2>/dev/null
    fi
fi

exit 0
