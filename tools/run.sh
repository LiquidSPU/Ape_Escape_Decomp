#!/bin/bash
# Play the built game in PCSX-Redux, no debugger attached.
#
# Usage:  bash build.sh            # once -- produces build/SCES_015.64
#         bash tools/run.sh [disc.cue]
#
# Injects the built boot EXE into a copy of your disc (ape.py build-disc ->
# build/Recomp Ape Escape (Europe)/) and boots that copy in PCSX-Redux with the
# dynarec. Pass a .cue to boot something else instead (e.g. the original disc).
# For source-level debugging use tools/debug.sh, which needs the APE_DEBUG=1 build.
#
# Finds the emulator the way tools/debug.sh does: $REDUX, default
# /Applications/PCSX-Redux.app on macOS; on Linux $REDUX (or pcsx-redux on $PATH)
# is the executable itself.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

EXE="${APE_BUILD:-build}/SCES_015.64"
RECOMP="build/Recomp Ape Escape (Europe)/Recomp Ape Escape (Europe).cue"
DISC="${1:-}"

if [ -z "$DISC" ]; then
    [ -f "$EXE" ] || { echo "error: $EXE missing -- run: bash build.sh" >&2; exit 1; }
    # rebuild the disc copy only when the EXE is newer than it
    if [ ! -f "$RECOMP" ] || [ "$EXE" -nt "$RECOMP" ]; then
        echo "== injecting $EXE into a copy of the disc =="
        python3 tools/ape.py build-disc
    fi
    DISC="$RECOMP"
fi
[ -f "$DISC" ] || { echo "error: no disc image at $DISC" >&2; exit 1; }

# -no-trace: Redux persists its instruction tracer in its config, and with it on
# the game does not advance (tools/debug.sh). -exec: nothing else on Redux's
# command line starts the CPU after -loadiso.
ARGS=(-no-trace -no-gdb -no-webserver \
    -loadiso "$PWD/$DISC" -exec "PCSX.resumeEmulator()")
echo "== starting PCSX-Redux on $DISC =="
case "$(uname -s)" in
    Darwin)
        REDUX="${REDUX:-/Applications/PCSX-Redux.app}"
        [ -d "$REDUX" ] || { echo "error: PCSX-Redux not found at $REDUX (set REDUX)" >&2; exit 1; }
        # `open -a`, not the binary: started from a shell with no window server
        # the app dies in ImGui's monitor-list assert (tools/debug.sh)
        open -a "$REDUX" --args "${ARGS[@]}" ;;
    *)
        REDUX="${REDUX:-$(command -v pcsx-redux || true)}"
        if [ -z "$REDUX" ]; then
            for candidate in "$HOME/Applications"/*.AppImage "$HOME/.local/bin"/*.AppImage; do
                [ -x "$candidate" ] || continue
                case "$(basename "$candidate")" in
                    PCSX*Redux*.AppImage) REDUX="$candidate"; break ;;
                esac
            done
        fi
        [ -n "$REDUX" ] && [ -x "$REDUX" ] || { echo "error: PCSX-Redux not found (set REDUX)" >&2; exit 1; }
        if [[ "$REDUX" == *.AppImage ]]; then
            exec env APPIMAGE_EXTRACT_AND_RUN=1 "$REDUX" "${ARGS[@]}"
        else
            exec "$REDUX" "${ARGS[@]}"
        fi
        ;;
esac
