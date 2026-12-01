#!/usr/bin/env bats
# setup-skill.bats — holds the boundary between commands/setup.md and
# skills/configuring-tmux/SKILL.md.
#
# The design's "Entry point" section put the judgement-heavy configuration work
# in a skill and left /clux:setup as the entry point. 3.3.0 shipped with all of
# it still inline in the command, recorded as a known issue. This file is what
# keeps it from sliding back.
#
# The boundary is worth a test because of what it is for: every rule has exactly
# one copy. Restating a rule in the command creates a second copy to drift from
# the first, which is the fault this repository has already paid for twice — two
# deploy lists that disagreed about path.sh (CHANGELOG 3.0.9), and a CONTRIBUTING
# file tree nothing checked. Both were silent until someone read them.

load test_helper

COMMAND="$REPO_ROOT/plugins/clux/commands/setup.md"
SKILL="$REPO_ROOT/plugins/clux/skills/configuring-tmux/SKILL.md"

@test "setup-skill: the skill exists with a name and a description in its frontmatter" {
    [ -f "$SKILL" ] || { echo "missing: $SKILL"; false; }
    # Frontmatter must be the first thing in the file, or the harness does not
    # read it as frontmatter at all.
    [ "$(head -1 "$SKILL")" = "---" ] || { echo "first line is not a --- fence"; false; }
    grep -q '^name: configuring-tmux$' "$SKILL" \
        || { echo "frontmatter has no 'name: configuring-tmux'"; false; }
    grep -q '^description: .' "$SKILL" \
        || { echo "frontmatter has no non-empty description"; false; }
}

@test "setup-skill: the command names the skill" {
    grep -qF 'clux:configuring-tmux' "$COMMAND" \
        || { echo "commands/setup.md does not name the skill it must invoke"; false; }
}

@test "setup-skill: the command stays an entry point and carries no procedure" {
    # Each of these is a marker of the procedure itself. Any one of them in the
    # command means a rule now has two homes.
    local leaked="" marker
    for marker in '## Phase' 'CRITICAL RULES' 'render-clux-conf.sh' 'deploy-manifest.txt' \
                  'Snippet S1' 'CLAUDE_PLUGIN_ROOT' 'status-format'; do
        grep -qF "$marker" "$COMMAND" && leaked="$leaked [$marker]"
    done
    [ -z "$leaked" ] || {
        echo "procedure leaked back into commands/setup.md:$leaked"
        echo "it belongs in skills/configuring-tmux/SKILL.md, and in only one of the two"
        false
    }
}

@test "setup-skill: the command is short enough to be read whole" {
    # Not a style rule. The command's whole job is to hand off, and a long one
    # is the shape the procedure grows back into.
    local n
    n=$(wc -l < "$COMMAND" | tr -d ' ')
    [ "$n" -le 80 ] || { echo "commands/setup.md is $n lines — too long for a hand-off"; false; }
}

@test "setup-skill: the skill still carries every load-bearing part of the procedure" {
    # The move was verbatim. This is the guard that it stayed that way: each
    # string below is a rule whose loss would be silent at setup time and
    # expensive afterwards.
    local missing="" part
    for part in 'CRITICAL RULES' \
                'CLAUDE_PLUGIN_ROOT' \
                'deploy-manifest.txt' \
                '#{@clux_session_bar}#(' \
                'byte-identical' \
                'tmux/scripts/' \
                'render-clux-conf.sh' \
                'verify-tmux-conf.sh' \
                'AskUserQuestion' \
                '@clux-agent-glyph-busy-frames' \
                '@clux-filter-mark' \
                'throttle.sh'; do
        grep -qF "$part" "$SKILL" || missing="$missing [$part]"
    done
    [ -z "$missing" ] || { echo "the skill lost:$missing"; false; }
}

@test "setup-skill: the ASCII-glyph-default rationale is unchanged and not caveated by the animation" {
    # The animated-busy-glyph design (2026-08-23) is explicit: the shipped
    # default stays ASCII, so this language does not change and does not
    # grow a caveat. Losing either string silently is exactly the kind of
    # drift this file exists to catch.
    local missing="" part
    for part in 'plain ASCII on purpose' \
                'owns the reflow'; do
        grep -qF "$part" "$SKILL" || missing="$missing [$part]"
    done
    [ -z "$missing" ] || { echo "the skill lost:$missing"; false; }
}

@test "setup-skill: the skill still carries all eight phases, in order" {
    local got
    got="$(grep -oE '^## Phase [1-8]' "$SKILL" | grep -oE '[1-8]' | tr -d '\n')"
    [ "$got" = "12345678" ] || {
        echo "expected phases 1-8 in order, found: $got"
        false
    }
}

@test "setup-skill: each notification question is single-select and has a Nothing option" {
    local section
    section="$(awk '/^### 3\.6/ { f = 1 } /^### 3\.7/ { f = 0 } f' "$SKILL")"
    local missing="" part
    for part in 'label: "Visual and sound"' 'label: "Visual only"' 'label: "Sound only"' \
                'label: "Nothing"' 'multiSelect: false'; do
        printf '%s\n' "$section" | grep -qF -- "$part" || missing="$missing [$part]"
    done
    [ -z "$missing" ] || { echo "section 3.6 lost:$missing"; false; }
    [[ "$section" != *'multiSelect: true'* ]]
}

@test "setup-skill: the agents command question offers auto mode, then bypassPermissions" {
    local section auto bypass
    section="$(awk '/^### 3\.3/ { f = 1 } /^### 3\.4/ { f = 0 } f' "$SKILL")"
    auto=$(printf '%s\n' "$section" | grep -nF 'label: "Auto mode"' | cut -d: -f1)
    bypass=$(printf '%s\n' "$section" | grep -nF 'label: "Bypass permissions"' | cut -d: -f1)
    [ -n "$auto" ] && [ -n "$bypass" ] && [ "$auto" -lt "$bypass" ]
    printf '%s\n' "$section" | grep -qF -- '--permission-mode bypassPermissions'
    # AskUserQuestion takes four options at most.
    [ "$(printf '%s\n' "$section" | awk '/question: "What should run in/ { f = 1 } /^```$/ { f = 0 } f' | grep -c 'label:')" -le 4 ]
}

@test "setup-skill: the runtime default of the agents command is the one the skill states" {
    local cmd='claude agents --cwd "$(pwd)" --permission-mode auto'
    grep -qF -- "'$cmd'" "$SCRIPTS_DIR/new-workspace.sh"
    grep -qF -- "Default \`$cmd\`" "$SKILL"
}

# 5.6.0: setup offers a notification only for an event that can need the
# user. The three questions are the three types that are on by default.
@test "setup-skill: 3.6 asks about notification, failure and quota, and no other type" {
    local section asked
    section="$(awk '/^### 3\.6/ { f = 1 } /^### 3\.7/ { f = 0 } f' "$SKILL")"
    asked="$(printf '%s\n' "$section" | grep -oE '^\*\*Step [0-9]+:\*\* Ask about \*\*[a-z]+\*\*' | grep -oE '[a-z]+\*\*$' | tr -d '*' | tr '\n' ' ')"
    [ "$asked" = "notification failure quota " ] || { echo "asked: $asked"; false; }
}

@test "setup-skill: the types 3.6 asks about are the types that are on by default" {
    run bash -c "
        export PATH='$BATS_TEST_TMPDIR/stubs:$PATH'
        source '$SCRIPTS_DIR/helpers.sh'
        for t in notification stop failure quota prompt teammate sessionend; do
            if [ \"\$(_get_notification_default_visual \"\$t\")\" = on ]; then printf '%s ' \"\$t\"; fi
        done
    "
    [ "$status" -eq 0 ]
    [ "$output" = "notification failure quota " ]
}

@test "setup-skill: 3.6 keeps a value that is set for a type with no question" {
    local section
    section="$(awk '/^### 3\.6/ { f = 1 } /^### 3\.7/ { f = 0 } f' "$SKILL")"
    printf '%s\n' "$section" | grep -qF 'Keep a value that is already set'
    # Detection must read each type, or there is no value to keep.
    grep -qF 'for t in notification failure quota stop prompt teammate sessionend; do' "$SKILL"
}
