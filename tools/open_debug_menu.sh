#!/bin/bash
# Open the dormant developer menu in the running Ape Escape game.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

APE_TOOLS="${APE_TOOLS:-$HOME/ape-tools}"
GDB="${GDB:-}"
if [ -z "$GDB" ]; then
    if [ -x "$APE_TOOLS/gdb-mips/bin/mipsel-none-elf-gdb" ]; then
        GDB="$APE_TOOLS/gdb-mips/bin/mipsel-none-elf-gdb"
    elif command -v gdb-multiarch >/dev/null 2>&1; then
        GDB="$(command -v gdb-multiarch)"
    elif command -v gdb >/dev/null 2>&1; then
        GDB="$(command -v gdb)"
    else
        echo "error: no MIPS-capable GDB found" >&2
        exit 1
    fi
fi

PORT="${PORT:-3333}"
ELF="build/debug/ape-debug.elf"
[ -f "$ELF" ] || { echo "error: $ELF missing -- run: APE_DEBUG=1 bash build.sh" >&2; exit 1; }

python3 - "$PORT" <<'PY'
import socket
import sys
s = socket.socket()
s.settimeout(0.5)
raise SystemExit(0 if s.connect_ex(("127.0.0.1", int(sys.argv[1]))) == 0 else 1)
PY

"$GDB" -q -readnow "$ELF" \
    -ex "set confirm off" \
    -ex "set pagination off" \
    -ex "set architecture mips:3000" \
    -ex "set directories $PWD" \
    -ex "target remote localhost:$PORT" \
    -ex "break *0x8005BFF4" \
    -ex "continue" \
    -ex "delete breakpoints" \
    -ex "set \$ra=0x8005BFF4" \
    -ex "jump *0x8005C9D4" \
    -ex "continue"
