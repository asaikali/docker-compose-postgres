#!/bin/sh
# Source from a task with . "${MISE_PROJECT_ROOT:?}/.mise/lib/terminal.sh"

set_terminal_title() {
    if [ -t 1 ] && [ "${TERM:-}" != dumb ]; then
        printf '\033]0;%s\007' "$1"
    fi
}

# Check the destination after any redirection, including messages sent to stderr.
terminal_message() {
    if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-}" != dumb ]; then
        printf '\033[%sm%s\033[0m\n' "$1" "$2"
    else
        printf '%s\n' "$2"
    fi
}

heading() { terminal_message '1;34' "$*"; }
info()    { terminal_message '36' "$*"; }
success() { terminal_message '32' "$*"; }
warn()    { terminal_message '33' "$*" >&2; }
error()   { terminal_message '31' "$*" >&2; }

die() {
    error "$*"
    exit 1
}

# Return 0 for yes, 1 for no, and 2 if the prompt cannot be answered.
confirm() (
    [ -t 0 ] || exit 2
    printf '%s [y/N] ' "$1" >&2
    IFS= read -r answer || exit 2
    case "$answer" in
        [yY]|[yY][eE][sS]) exit 0 ;;
        *) exit 1 ;;
    esac
)

open_browser() {
    case "$(uname -s)" in
        Darwin) open "$1" ;;
        MINGW*|MSYS*|CYGWIN*) explorer.exe "$1" ;;
        Linux)
            if [ -n "${WSL_DISTRO_NAME:-}${WSL_INTEROP:-}" ] || uname -r | grep -qi microsoft; then
                if command -v wslview >/dev/null 2>&1; then
                    wslview "$1"
                    return
                fi
                if command -v explorer.exe >/dev/null 2>&1; then
                    explorer.exe "$1"
                    return
                fi
            fi
            xdg-open "$1"
            ;;
        *)
            error "Cannot open a browser automatically. Open $1 manually."
            return 1
            ;;
    esac
}
