#!/bin/sh
# Shared POSIX shell helpers for mise tasks. Source this file so the functions
# are available in the calling shell. The task controls its own shell options.
#
# Example task
#   #!/bin/sh
#   #MISE raw=true
#   set -eu
#   . "${MISE_PROJECT_ROOT:?}/.mise/lib/terminal.sh"
#   set_terminal_title "api"
#   info "Starting the API..."
#   exec ./mvnw spring-boot:run

# set_terminal_title "title"
# Ask the terminal to set its window or tab title using the OSC 0 escape
# sequence. Skip redirected output and dumb terminals. The shell or terminal
# controls whether the title changes back when the task finishes.
set_terminal_title() {
    if [ -t 1 ] && [ "${TERM:-}" != dumb ]; then
        printf '\033]0;%s\007' "$1"
    fi
}

# Internal formatter. The first argument is an ANSI style code and the second
# is literal text. Use plain text when NO_COLOR is nonempty, TERM is dumb, or
# the destination is a file or pipe. The stderr helpers redirect before this
# check, so stdout and stderr can be coloured independently.
terminal_message() {
    if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-}" != dumb ]; then
        printf '\033[%sm%s\033[0m\n' "$1" "$2"
    else
        printf '%s\n' "$2"
    fi
}

# Write a section heading, progress update or success message to stdout.
heading() { terminal_message '1;34' "$*"; }
info()    { terminal_message '36' "$*"; }
success() { terminal_message '32' "$*"; }

# Write diagnostics to stderr. The calling task decides whether to continue.
warn()    { terminal_message '33' "$*" >&2; }
error()   { terminal_message '31' "$*" >&2; }

# Print an error to stderr and exit the calling script with status 1.
#   [ -n "$port" ] || die "No published port found."
die() {
    error "$*"
    exit 1
}

# confirm "Continue?"
# Prompt on stderr and read one line from an interactive stdin. Add
# `#MISE raw=true` to interactive tasks for direct terminal access.
#
#   0  The user entered y or yes (case-insensitive).
#   1  The user pressed Enter or entered any other answer.
#   2  Stdin is non-interactive or the read failed (including Ctrl+D).
#
# With set -e, use confirm in a conditional so the task can handle a refusal.
#   if confirm "Open the dashboard?"; then
#       open_browser "$url"
#   fi
#
# The parentheses keep 'answer' and the exit commands local to a subshell.
confirm() (
    [ -t 0 ] || exit 2
    printf '%s [y/N] ' "$1" >&2
    IFS= read -r answer || exit 2
    case "$answer" in
        [yY]|[yY][eE][sS]) exit 0 ;;
        *) exit 1 ;;
    esac
)

# open_browser "http://localhost:15433"
# Ask the default browser to open a URL and return the launcher's exit status.
# On WSL, prefer wslview, then explorer.exe. Use xdg-open if neither is
# installed. The caller is responsible for checking service readiness.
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
