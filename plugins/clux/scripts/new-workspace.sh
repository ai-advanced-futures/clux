#!/usr/bin/env bash

# Builds the clux workspace: window "---" at index 0 running the editor,
# window "<session>-claude" at index 1 running the agents dashboard, both names pinned
# with automatic-rename off. That layout is the one default shape and does
# not change (see docs/superpowers/specs/2026-08-16-clux-session-surface-design.md).
#
# Port of new-session.sh (404pilo/config, tmux/scripts/). What changed:
#   - the directory resolver, the editor, and the agents-dashboard command are
#     now @clux-* options instead of hardcoded autojump/nvim/claude, each with
#     a documented fallback so a bare machine still gets a working workspace;
#   - windows are addressed by the window ID new-session/new-window hand back
#     (-P -F '#{window_id}'), not by index, removing a whole class of
#     renumbering bugs;
#   - base-index is read from tmux, not hardcoded — the move-window to index 0
#     runs only when base-index > 0;
#   - has-session is checked with a leading "=" for exact matching before
#     creating, so a name that is a prefix of an existing session no longer
#     collides with it;
#   - the script derives its own socket from $TMUX so it also runs detached —
#     from a plain shell, or under bats.
#
# Usage: new-workspace.sh [--restore | --resolve] <folder-name>
#   (no flag)  build or switch to the workspace, switch the client to it, and
#              save it on top of the prefix + A list (workspace-history.sh)
#   --restore  build the workspace, but do not switch the client and do not
#              change the list. No clux script uses it since 5.1.0 (it was
#              "Open all" in the old prefix + A list)
#   --resolve  print the absolute folder <folder-name> resolves to, and build
#              nothing. Ctrl-E in the prefix + A box uses it for the new
#              folder of a saved workspace
# The workspace (session) name is NOT an argument here — it is read back from
# the transient @clux-new-workspace-name option (written by
# new-workspace-prompt.sh) and unset immediately, before any other work, so a
# stale value can never leak into an unrelated invocation.

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./helpers.sh
# shellcheck disable=SC1091
source "$CURRENT_DIR/helpers.sh"

MODE=open
case "${1:-}" in
    --restore) MODE=restore; shift ;;
    --resolve) MODE=resolve; shift ;;
esac
FOLDER_NAME="${1:-}"
HISTORY="$CURRENT_DIR/workspace-history.sh"

# Socket derivation: -S "${TMUX%%,*}" when $TMUX is set, plain "tmux"
# (default socket) otherwise. Every tmux call below goes through this one
# wrapper, so the script works the same attached or fully detached.
if [ -n "${TMUX:-}" ]; then
    TMUX_SOCKET="${TMUX%%,*}"
    _tmux() { tmux -S "$TMUX_SOCKET" "$@"; }
else
    _tmux() { tmux "$@"; }
fi

# A plain path, with no "." or ".." parts, so the list shows one form of a
# folder and the same folder never gets two lines.
_clux_abs_dir() {
    (cd "$1" 2>/dev/null && pwd)
}

if [ "$MODE" = resolve ]; then
    [ -n "$FOLDER_NAME" ] || exit 1
    SESSION_NAME=""
else
    SESSION_NAME=$(_tmux show-option -gqv "@clux-new-workspace-name" 2>/dev/null)
    _tmux set-option -gu "@clux-new-workspace-name" 2>/dev/null

    if [ -z "$SESSION_NAME" ]; then
        exit 0
    fi

    # Default folder name to the session name.
    if [ -z "$FOLDER_NAME" ]; then
        FOLDER_NAME="$SESSION_NAME"
    fi

    # Exact match ("=name") — "has-session -t foo" without the "=" also matches
    # "foobar", a live bug in the original. On a hit, land on the existing
    # session instead of failing.
    if _tmux has-session -t "=$SESSION_NAME" 2>/dev/null; then
        [ "$MODE" = restore ] && exit 0
        # Save it too: the user asked for this workspace again, so it goes on
        # top of the list. Its folder is the one the session started in.
        live_dir=$(_tmux display-message -p -t "=$SESSION_NAME:" '#{session_path}' 2>/dev/null)
        [ -n "$live_dir" ] && "$HISTORY" add "$SESSION_NAME" "$live_dir" 2>/dev/null
        if [ -n "${TMUX:-}" ]; then
            _tmux switch-client -t "=$SESSION_NAME"
        else
            printf '%s\n' "$SESSION_NAME"
        fi
        exit 0
    fi
fi

_clux_expand_tilde() {
    case "$1" in
        "~") printf '%s' "$HOME" ;;
        "~/"*) printf '%s' "${HOME}/${1#\~/}" ;;
        *) printf '%s' "$1" ;;
    esac
}

# Existing-directory short-circuit: absolute, ~-prefixed, or relative to the
# invoking pane's path. Wins in EVERY @clux-dir-resolver mode, before the
# resolver is consulted. With no invoking pane ($TMUX unset — a plain shell
# or bats), the script's own working directory stands in for the pane path.
_clux_resolve_existing_dir() {
    local input="$1" pane_path="$2" expanded
    expanded=$(_clux_expand_tilde "$input")
    case "$expanded" in
        /*)
            [ -d "$expanded" ] && { printf '%s' "$expanded"; return 0; }
            return 1
            ;;
    esac
    if [ -n "$pane_path" ] && [ -d "$pane_path/$expanded" ]; then
        printf '%s' "$pane_path/$expanded"
        return 0
    fi
    return 1
}

if [ -n "${TMUX:-}" ]; then
    PANE_PATH=$(_tmux display-message -p '#{pane_current_path}' 2>/dev/null)
else
    PANE_PATH="$PWD"
fi

PROJECT_DIR=""
if resolved=$(_clux_resolve_existing_dir "$FOLDER_NAME" "$PANE_PATH"); then
    PROJECT_DIR="$resolved"
fi

# @clux-dir-resolver: autojump | zoxide | path (default path). A missing
# resolver binary degrades to path mode plus one display-message; "path" mode
# adds nothing beyond the existing-directory check above, since it IS that
# check (treat the input as a path, expand ~).
if [ -z "$PROJECT_DIR" ]; then
    RESOLVER_MODE=$(get_tmux_option "@clux-dir-resolver" "path")
    case "$RESOLVER_MODE" in
        autojump)
            if command -v autojump >/dev/null 2>&1; then
                # autojump requires this env var when called outside shell integration
                export AUTOJUMP_SOURCED=1
                candidate=$(autojump "$FOLDER_NAME" 2>/dev/null)
                [ -n "$candidate" ] && [ -d "$candidate" ] && PROJECT_DIR="$candidate"
            else
                _tmux display-message "clux: autojump not found, using plain path" 2>/dev/null
            fi
            ;;
        zoxide)
            if command -v zoxide >/dev/null 2>&1; then
                candidate=$(zoxide query -- "$FOLDER_NAME" 2>/dev/null)
                [ -n "$candidate" ] && [ -d "$candidate" ] && PROJECT_DIR="$candidate"
            else
                _tmux display-message "clux: zoxide not found, using plain path" 2>/dev/null
            fi
            ;;
    esac
fi

# Unresolvable: create nothing — a session with a window in the wrong
# directory is worse than no session.
if [ -z "$PROJECT_DIR" ]; then
    _tmux display-message "clux: no directory for '$FOLDER_NAME'" 2>/dev/null
    exit 1
fi
PROJECT_DIR=$(_clux_abs_dir "$PROJECT_DIR") || exit 1

if [ "$MODE" = resolve ]; then
    printf '%s\n' "$PROJECT_DIR"
    exit 0
fi

# @clux-editor: value as configured; when unset entirely, the run-time ladder
# is nvim, then vim, then the "none" sentinel. $EDITOR is a SETUP-time-only
# signal (the configuring-tmux skill's --allow-env path) — never read here,
# so the workspace cannot differ per client environment.
_clux_get_editor() {
    local val
    val=$(get_tmux_option "@clux-editor" "")
    if [ -n "$val" ]; then
        printf '%s' "$val"
        return
    fi
    if command -v nvim >/dev/null 2>&1; then
        printf 'nvim'
    elif command -v vim >/dev/null 2>&1; then
        printf 'vim'
    else
        printf 'none'
    fi
}

# @clux-agents-command: the default runs background sessions in auto mode. The
# literal $(pwd) must survive — it is expanded by the target pane's own shell
# after send-keys, not by this script — so the fallback here is single-quoted.
_clux_get_agents_command() {
    get_tmux_option "@clux-agents-command" 'claude agents --cwd "$(pwd)" --permission-mode auto'
}

EDITOR_CMD=$(_clux_get_editor)
AGENTS_CMD=$(_clux_get_agents_command)

BASE_INDEX=$(_tmux show-option -gqv base-index 2>/dev/null)
[ -z "$BASE_INDEX" ] && BASE_INDEX=0

# Create session — window starts at base-index, named "---".
if [ -n "${TMUX:-}" ]; then
    WIN_ID_EDITOR=$(TMUX="" tmux -S "$TMUX_SOCKET" new-session -d -s "$SESSION_NAME" \
        -c "$PROJECT_DIR" -n "---" -P -F '#{window_id}')
else
    WIN_ID_EDITOR=$(tmux new-session -d -s "$SESSION_NAME" \
        -c "$PROJECT_DIR" -n "---" -P -F '#{window_id}')
fi

# A failed create hands back an EMPTY window id, and tmux reads an empty
# target as "the current pane" (verified: `send-keys -t ""` types into the
# pane the user is looking at). Unguarded, a session tmux refused to create
# would have the editor command — and further down the agents command — typed
# into whatever the user was doing. Refuse instead.
if [ -z "$WIN_ID_EDITOR" ]; then
    _tmux display-message "clux: could not create session '$SESSION_NAME'" 2>/dev/null
    exit 1
fi

# Pin the name. The "---" window is always created and pinned, regardless of
# the editor choice — the "none" sentinel means nothing is sent to it, not
# that it does not exist, so the workspace shape stays the one default shape.
_tmux set-option -w -t "$WIN_ID_EDITOR" automatic-rename off
if [ "$EDITOR_CMD" != "none" ]; then
    _tmux send-keys -t "$WIN_ID_EDITOR" "$EDITOR_CMD" Enter
fi

# Move to index 0 only when base-index put it somewhere else.
if [ "$BASE_INDEX" -gt 0 ] 2>/dev/null; then
    _tmux move-window -s "$WIN_ID_EDITOR" -t "${SESSION_NAME}:0"
fi

# Create the agents window, named "<session>-claude" (next available index
# after the editor window), so the bar tells it from the "---" editor window.
WIN_ID_CLAUDE=$(_tmux new-window -t "$SESSION_NAME" -n "${SESSION_NAME}-claude" -c "$PROJECT_DIR" \
    -P -F '#{window_id}')
# Same empty-target trap as above, and this one is reachable even on a session
# tmux DID create: a name holding a ":" makes "-t <name>" parse as
# session:window, so new-window fails with "can't find window: …" while the
# session itself exists.
if [ -z "$WIN_ID_CLAUDE" ]; then
    _tmux display-message "clux: could not add the claude window to '$SESSION_NAME'" 2>/dev/null
    exit 1
fi
_tmux set-option -w -t "$WIN_ID_CLAUDE" automatic-rename off
if [ "$AGENTS_CMD" != "none" ]; then
    _tmux send-keys -t "$WIN_ID_CLAUDE" "$AGENTS_CMD" Enter
fi

# Select the editor window.
_tmux select-window -t "$WIN_ID_EDITOR"

[ "$MODE" = restore ] && exit 0

"$HISTORY" add "$SESSION_NAME" "$PROJECT_DIR" 2>/dev/null

# Switch to the new session when there is a client to switch; otherwise print
# the name and let the caller (a plain shell, or bats) decide what to do.
if [ -n "${TMUX:-}" ]; then
    _tmux switch-client -t "$SESSION_NAME"
else
    printf '%s\n' "$SESSION_NAME"
fi

exit 0
