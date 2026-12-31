#!/usr/bin/env bash
# Cross-platform tmux clipboard helper (macOS pbcopy, Wayland wl-copy, X11 xsel/xclip,
# remote SSH tunnel, or OSC 52 fallback).

set -eu

is_app_installed() {
    command -v "$1" >/dev/null 2>&1
}

# Read data either from stdin or from file arguments
buf="$(cat "$@")"

copy_backend_remote_tunnel_port="$(tmux show-option -gvq "@copy_backend_remote_tunnel_port" 2>/dev/null || true)"
copy_use_osc52_fallback="$(tmux show-option -gvq "@copy_use_osc52_fallback" 2>/dev/null || true)"

# Resolve copy backend: pbcopy (macOS), reattach-to-user-namespace (legacy macOS),
# wl-copy (Wayland), xsel/xclip (X11 Linux), or remote tunnel port.
if is_app_installed pbcopy; then
    printf '%s' "$buf" | pbcopy
    exit 0
elif is_app_installed reattach-to-user-namespace; then
    printf '%s' "$buf" | reattach-to-user-namespace pbcopy
    exit 0
elif [ -n "${WAYLAND_DISPLAY-}" ] && is_app_installed wl-copy; then
    printf '%s' "$buf" | wl-copy
    exit 0
elif [ -n "${DISPLAY-}" ] && is_app_installed xsel; then
    printf '%s' "$buf" | xsel -i --clipboard
    exit 0
elif [ -n "${DISPLAY-}" ] && is_app_installed xclip; then
    printf '%s' "$buf" | xclip -i -f -selection primary | xclip -i -selection clipboard
    exit 0
elif [ -n "${copy_backend_remote_tunnel_port-}" ] \
    && (ss -tln 2>/dev/null || netstat -f inet -nl 2>/dev/null || netstat -4 -nl 2>/dev/null) \
        | grep -q "[.:]${copy_backend_remote_tunnel_port}"; then
    printf '%s' "$buf" | nc localhost "$copy_backend_remote_tunnel_port"
    exit 0
fi

# Fallback to OSC 52 ANSI escape sequences if enabled
if [ "$copy_use_osc52_fallback" = "off" ]; then
    exit 0
fi

buflen="$(printf '%s' "$buf" | wc -c)"
maxlen=74994

if [ "$buflen" -gt "$maxlen" ]; then
    printf 'input is %d bytes too long\n' "$((buflen - maxlen))" >&2
fi

b64="$(printf '%s' "$buf" | head -c "$maxlen" | base64 | tr -d '\r\n')"
esc="\033Ptmux;\033\033]52;c;${b64}\a\033\\"

pane_active_tty="$(tmux list-panes -F "#{pane_active} #{pane_tty}" | awk '$1=="1" { print $2 }')"
target_tty="${SSH_TTY:-$pane_active_tty}"

if [ -n "$target_tty" ]; then
    printf '%b' "$esc" > "$target_tty"
fi
