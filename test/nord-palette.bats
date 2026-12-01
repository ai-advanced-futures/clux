#!/usr/bin/env bats
# nord-palette.bats — the bar that clux draws uses the Nord palette when no
# option is set. A named colour (cyan, magenta, colour245) takes the colours of
# the terminal, so it must not be a default of the bar.

load test_helper

NORD=" #2E3440 #3B4252 #434C5E #4C566A #D8DEE9 #E5E9F0 #ECEFF4 #8FBCBB #88C0D0 #81A1C1 #5E81AC #BF616A #D08770 #EBCB8B #A3BE8C #B48EAD "

# bar_defaults — each colour default of the bar, one style a line.
bar_defaults() {
    # session-list.sh: name="${name:-value}" for *_style and *_color.
    sed -nE 's/^[a-z_]*_(style|color)="\$\{[a-z_]*:-(.*)\}"$/\2/p' "$SCRIPTS_DIR/session-list.sh"
    sed -nE 's/.*get_tmux_option "@clux-(bar-[a-z-]*-style|agent-[a-z]*-color)" *"([^"]*)".*/\2/p' "$SCRIPTS_DIR/helpers.sh"
    sed -nE 's/.*get_tmux_option "@claude-notify-(bg|fg)" "([^"]*)".*/\2/p' "$SCRIPTS_DIR/helpers.sh"
    sed -nE 's/^NOTIFY_(BG|FG)="\$\{CLUX_NOTIFY_(BG|FG):-(.*)\}"$/\3/p' "$SCRIPTS_DIR/show-notification.sh"
}

@test "nord: each bar colour default is a Nord colour" {
    local style part n=0
    while IFS= read -r style; do
        for part in ${style//,/ }; do
            part="${part#fg=}"; part="${part#bg=}"
            [ "$part" = bold ] && continue
            [[ "$NORD" == *" $part "* ]] || { echo "not Nord: '$part' in '$style'"; false; }
            n=$((n + 1))
        done
    done < <(bar_defaults)
    # session-list.sh 13, helpers.sh 8 and 2, show-notification.sh 2. A sed
    # pattern that stops matching must fail here, not pass.
    [ "$n" -eq 25 ] || { echo "found $n colours, want 25"; false; }
}

@test "nord: session-list.sh and helpers.sh state the same default for each shared option" {
    local pair var opt a b
    for pair in name_attached_style:@clux-bar-name-attached-style bracket_style:@clux-bar-bracket-style \
                separator_style:@clux-bar-separator-style busy_color:@clux-agent-busy-color \
                needs_color:@clux-agent-needs-color done_color:@clux-agent-done-color \
                fail_color:@clux-agent-fail-color; do
        var="${pair%%:*}"; opt="${pair#*:}"
        a=$(sed -nE "s/^${var}=\"\\\$\{${var}:-(.*)\}\"\$/\1/p" "$SCRIPTS_DIR/session-list.sh")
        b=$(sed -nE "s/.*get_tmux_option \"${opt}\" *\"([^\"]*)\".*/\1/p" "$SCRIPTS_DIR/helpers.sh")
        [ -n "$a" ] && [ "$a" = "$b" ] || { echo "$opt: session-list.sh '$a', helpers.sh '$b'"; false; }
    done
}

@test "nord: helpers.sh and show-notification.sh state the same notification colours" {
    local pair opt var a b
    for pair in bg:BG fg:FG; do
        opt="${pair%%:*}"; var="${pair#*:}"
        a=$(sed -nE "s/.*get_tmux_option \"@claude-notify-${opt}\" \"([^\"]*)\".*/\1/p" "$SCRIPTS_DIR/helpers.sh")
        b=$(sed -nE "s/^NOTIFY_${var}=\"\\\$\{CLUX_NOTIFY_${var}:-(.*)\}\"\$/\1/p" "$SCRIPTS_DIR/show-notification.sh")
        [ -n "$a" ] && [ "$a" = "$b" ] || { echo "notify $opt: helpers.sh '$a', show-notification.sh '$b'"; false; }
    done
}
