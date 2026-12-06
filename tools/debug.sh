#!/bin/bash
# Source-level debugging: PCSX-Redux's GDB server + the full-symbol debug build.
#
# Usage:  APE_DEBUG=1 bash build.sh     # once -- produces build/debug/
#         bash tools/debug.sh [disc.cue]
#         bash tools/debug.sh --server [disc.cue]  # start Redux for VS Code
#         bash tools/debug.sh --commands FILE [disc.cue]  # run gdb commands, no prompt
#
# Boots the disc in PCSX-Redux and attaches gdb to it with build/debug's symbols,
# leaving you at a gdb prompt inside the running game. `break Game_Main_8005BDE0`,
# `bt`, `next`, `info locals`, `ptype p` all work in every C function.
# Quit gdb with `quit`;
# Redux stays up (and is resumed through its web API when that is enabled), so
# you can re-attach without rebooting the game.
# `--server` stops after starting Redux, letting VS Code's cppdbg attach instead.
# `--commands FILE` runs a gdb command file in batch mode (scripted sessions).
#
# The debug ELF describes the *retail* executable byte for byte, so it is just
# as valid against an original disc as against build/Recomp Ape Escape (Europe).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

SERVER_ONLY=0
COMMANDS=""
case "${1:-}" in
    --server) SERVER_ONLY=1; shift ;;
    --commands) COMMANDS="${2:?--commands needs a gdb command file}"; shift 2 ;;
    --help|-h)
        sed -n '1,16p' "$0"
        exit 0
        ;;
esac

APE_TOOLS="${APE_TOOLS:-$HOME/ape-tools}"
GDB="${GDB:-}"
if [ -z "$GDB" ]; then
    if [ -x "$APE_TOOLS/gdb-mips/bin/mipsel-none-elf-gdb" ]; then
        GDB="$APE_TOOLS/gdb-mips/bin/mipsel-none-elf-gdb"
    elif command -v gdb-multiarch >/dev/null 2>&1; then
        GDB="$(command -v gdb-multiarch)"
    elif command -v gdb >/dev/null 2>&1; then
        GDB="$(command -v gdb)"
    fi
fi
REDUX="${REDUX:-/Applications/PCSX-Redux.app}"
if [ "$(uname -s)" != "Darwin" ] && [ "$REDUX" = "/Applications/PCSX-Redux.app" ]; then
    REDUX="${PCSX_REDUX:-$(command -v pcsx-redux || true)}"
    if [ -z "$REDUX" ]; then
        for candidate in "$HOME/Applications"/*.AppImage "$HOME/.local/bin"/*.AppImage; do
            [ -x "$candidate" ] || continue
            case "$(basename "$candidate")" in
                PCSX*Redux*.AppImage) REDUX="$candidate"; break ;;
            esac
        done
    fi
fi
PORT="${PORT:-3333}"
WEB_PORT="${WEB_PORT:-8080}"   # Redux web server, used only to resume after gdb
ELF="build/debug/ape-debug.elf"
DEBUG_EXE="build/debug/SCES_015.64"
RECOMP_DISC="build/Recomp Ape Escape (Europe)/Recomp Ape Escape (Europe).cue"
DISC="${1:-}"
if [ -z "$DISC" ]; then
    if [ -f "$DEBUG_EXE" ] && { [ ! -f "$RECOMP_DISC" ] || [ "$DEBUG_EXE" -nt "$RECOMP_DISC" ]; }; then
        echo "== injecting $DEBUG_EXE into a copy of the disc =="
        APE_BUILD=build/debug python3 tools/ape.py build-disc
    fi
    DISC="$RECOMP_DISC"
fi

[ -f "$ELF" ] || { echo "error: $ELF missing -- run: APE_DEBUG=1 bash build.sh" >&2; exit 1; }
[ -x "$GDB" ] || { echo "error: no MIPS gdb at $GDB" >&2
                   echo "run: bash tools/setup_toolchain.sh" >&2; exit 1; }
[ -e "$REDUX" ] || { echo "error: PCSX-Redux not found at $REDUX" >&2; exit 1; }
[ -d "$REDUX" ] || [ -x "$REDUX" ] || { echo "error: PCSX-Redux is not executable: $REDUX" >&2; exit 1; }
[ -f "$DISC" ] || { echo "error: no disc image at $DISC" >&2; exit 1; }

port_open() {
    python3 - "$PORT" <<'PY'
import socket
import sys
s = socket.socket()
s.settimeout(0.2)
raise SystemExit(0 if s.connect_ex(("127.0.0.1", int(sys.argv[1]))) == 0 else 1)
PY
}

if ! port_open; then
    # Four things here are not optional. `open -a` rather than running the
    # binary: launched straight from a shell with no window server the app dies
    # in ImGui's monitor-list assert. -interpreter: the dynarec does not serve
    # GDB breakpoints (they simply never fire). -exec: nothing on Redux's command
    # line boots the disc, and until the CPU is actually executing its GDB stub
    # answers every packet with "timeout", which gdb reports as `Remote replied
    # unexpectedly`. -no-trace: Redux's instruction tracer is persisted in
    # ~/.config/pcsx-redux/pcsx.json, and leaving it on costs everything --
    # measured, the game does not advance at all and burns a full core, against
    # full PAL speed at ~60% of one core with it off.
    echo "== starting PCSX-Redux on $DISC =="
    ARGS=(-interpreter -no-trace -debugger -gdb -gdb-port "$PORT" \
        -webserver -webserver-port "$WEB_PORT" \
        -loadiso "$PWD/$DISC" -exec "PCSX.resumeEmulator()")
    case "$(uname -s)" in
        Darwin)
            open -a "$REDUX" --args "${ARGS[@]}" ;;
        *)
            if [[ "$REDUX" == *.AppImage ]]; then
                nohup env APPIMAGE_EXTRACT_AND_RUN=1 "$REDUX" "${ARGS[@]}" >/dev/null 2>&1 &
            else
                nohup "$REDUX" "${ARGS[@]}" >/dev/null 2>&1 &
            fi
            ;;
    esac
    for _ in $(seq 30); do
        port_open && break
        sleep 1
    done
    port_open || {
        echo "error: PCSX-Redux did not open GDB port $PORT" >&2
        exit 1
    }
    sleep 3        # let the BIOS hand over to the game before gdb interrupts it
fi

[ "$SERVER_ONLY" = "1" ] && exit 0

# -readnow: gdb 12.1 asserts (psymtab.c, expand_symtabs_matching) on a `break file.c:LINE`
# against these stabs when it reads symbols lazily; reading them all at load avoids it
# and costs a fraction of a second. .vscode/launch.json passes it too.
GDB_ARGS=(-q -readnow "$ELF"
    -ex "set confirm off"
    -ex "set pagination off"
    -ex "set architecture mips:3000"   # the ELF says mips:4000 and gdb warns
    -ex "set directories $PWD")
if [ -n "$COMMANDS" ]; then
    # Commands that do not come from a terminal make gdb 12 run `continue` in
    # the background, so the next command fails with "Cannot execute this
    # command while the target is running"; target-async off makes it wait.
    GDB_ARGS+=(-batch -ex "maint set target-async off"
               -ex "target remote localhost:$PORT" -x "$COMMANDS")
else
    GDB_ARGS+=(-ex "target remote localhost:$PORT")
fi
status=0
"$GDB" "${GDB_ARGS[@]}" || status=$?

# Attaching stops the CPU, and Redux's stub does not implement detach ("Remote
# doesn't know how to detach"), so the game would stay paused after gdb exits.
# Resume it through the web API when Redux has its web server on (port 8080).
if curl -s -m 2 -o /dev/null -X POST \
        "http://127.0.0.1:${WEB_PORT}/api/v1/execution-flow?function=resume"; then
    echo "== game resumed =="
else
    echo "== Redux is paused where gdb left it; re-attach and 'continue' =="
fi
exit $status
