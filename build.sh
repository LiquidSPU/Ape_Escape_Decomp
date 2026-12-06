#!/bin/bash
# Build a code image from asm/ + src/ and verify it is byte-identical to the original.
#
# Usage:  bash build.sh [image]      image = main (default) | mini1 | mini2 | mini3
#                                   | bns.<OFFSET> (one KKIIDDZZ.BNS overlay,
#                                     e.g. bns.000000 -- tools/data/bns_segments.json)
#                                   | all (every image, one ok/FAIL line each,
#                                     logs in build/logs/)
# Output: build/SCES_015.64          (+ MATCH/MISMATCH verdict; nonzero exit on mismatch)
#         build/<image>/<FILE>.EXE   for an overlay
#
# The overlays are separate PS-EXEs that load at 0x80100000, each linking its own
# private copy of the Psy-Q SDK. `ape.py disasm --image <k> --verify` produces
# their ground-truth asm/<k>.s; $APE_IMAGE tells every ape.py subcommand which
# image's geometry, asm dump, src/ directory and psyq map to use.
#
# PINNED native compilers and assembler tools: tools/setup_toolchain.sh.
# ape.py cc-config selects compiler flags; --assembler selects the independent
# assembler family. Audited image/address assignments override the fallback.
#   maspsx: ASPSX 2.79 emulation -> GNU as
#   gas:    tested historical move/div macro expansion -> GNU as
#   maspsx-ep / gas-ep: ape.py reorder-epilogue first (pinned per function)
# A pin may also name GCC 2.95.2 or an ORIGINAL PsyQ 4.x CC1PSX.EXE (run via
# win32emu); only the compiler changes, the assembler family is the same.
# Neither path performs target-specific instruction or delay-slot rewriting.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# --- toolchain locations ($APE_TOOLS, default ~/ape-tools) ---
APE_TOOLS="${APE_TOOLS:-$HOME/ape-tools}"
AS="$APE_TOOLS/binutils-mips/bin/mips-linux-gnu-as"
LD="$APE_TOOLS/binutils-mips/bin/mips-linux-gnu-ld"
OBJCOPY="$APE_TOOLS/binutils-mips/bin/mips-linux-gnu-objcopy"
NM="$APE_TOOLS/binutils-mips/bin/mips-linux-gnu-nm"
# setup_toolchain.sh installs its pinned uv in $APE_TOOLS/uv (older setups: ~/.local/bin)
UV="${UV:-$APE_TOOLS/uv/uv}"
[ -e "$UV" ] || UV="$HOME/.local/bin/uv"
# setup_toolchain.sh installs this pinned runtime. Prefer it over asking uv to
# probe its cache; the latter is unnecessary and fails in restricted shells.
PY312="${PY312:-$APE_TOOLS/pybin/python3}"
if [ ! -e "$PY312" ] && [ -e "$UV" ]; then
    PY312="$("$UV" python find 3.12 2>/dev/null || true)"
fi
MASPSX="$APE_TOOLS/maspsx/maspsx.py"
for tool in "$APE_TOOLS/gcc-2.7.2-psx/cc1" "$APE_TOOLS/gcc-2.8.1-psx/cc1" \
            "$AS" "$LD" "$OBJCOPY" "$NM" "$PY312" "$MASPSX"; do
    [ -e "$tool" ] || { echo "error: missing toolchain component: $tool" >&2
                        echo "run: bash tools/setup_toolchain.sh" >&2; exit 1; }
done

# --- `all`: every image with a disassembly, one line of verdict each ---
if [ "${1:-}" = "all" ]; then
    mkdir -p build/logs
    # main first: on a fresh checkout its build extracts every image from the disc
    failed=0
    for key in $(python3 tools/ape.py image-keys); do
        if APE_SKIP_PROGRESS=1 bash "$0" "$key" > "build/logs/$key.log" 2>&1; then
            echo "  ok    $key"
        else
            echo "  FAIL  $key  (build/logs/$key.log)"
            failed=$((failed + 1))
        fi
    done
    [ "$failed" -eq 0 ] || { echo "$failed image(s) did not match" >&2; exit 1; }
    echo "every image is byte-identical"
    exit 0
fi

# --- which image ($APE_IMAGE reaches every ape.py subcommand) ---
# The positional arg wins, but an inherited $APE_IMAGE is honoured when it is
# absent, so `APE_IMAGE=mini3 <anything that shells out to build.sh>` builds
# MINI3 rather than the main EXE.
IMAGE="${1:-${APE_IMAGE:-main}}"
export APE_IMAGE="$IMAGE"
eval "$(python3 tools/ape.py image-vars "$IMAGE")"   # ORIG_FILE, ENTRY, SRC_DIR

APE="python3 tools/ape.py"

# --- optional debug build: APE_DEBUG=1 bash build.sh ---
# Writes a full-symbol build/debug/ tree for source-level debugging under a GDB
# server (PCSX-Redux). The flat SCES_015.64 must still come out byte-identical:
# the debug directives only add non-alloc sections, which objcopy drops. Step 5
# verifies that rather than assuming it. Three changes are needed:
#   * $APE_BUILD moves the whole tree to build/debug/, so a later ordinary build
#     cannot silently overwrite the debug ELF (they used to share build/ape.elf)
#   * cpp WITHOUT -P, so its line markers survive and the line table points at
#     src/*.c instead of at line numbers in the preprocessed .i
#   * cc1 -gstabs+, not -g. -g emits COFF .def records carrying the types and
#     locals, which the ELF assembler cannot parse and strip-coff-debug had to
#     throw away -- that is why the old debug build was line-info-only. stabs
#     goes through the same assembler as ordinary directives, so structs,
#     typedefs, parameters and locals all survive into .stab/.stabstr.
APE_DEBUG="${APE_DEBUG:-0}"
if [ "$APE_DEBUG" = "1" ]; then
    export APE_BUILD="build/debug"
    CPPFLAGS=(-DAPE_DEBUG=1)            # keep '# line' markers
    CC1_DEBUG=(-gstabs+)
    echo "== debug build: full stabs symbols -> build/debug/ape-debug.elf =="
else
    CPPFLAGS=(-P)
    CC1_DEBUG=()
fi
if [ "$IMAGE" != "main" ] && [ -z "${APE_BUILD:-}" ]; then
    export APE_BUILD="build/$IMAGE"
fi
OUT="${APE_BUILD:-build}"
ELF="$OUT/ape.elf"
[ "$APE_DEBUG" = "1" ] && ELF="$OUT/ape-debug.elf"

ORIG="orig/$ORIG_FILE"
# every image comes off the user's own disc; the whole set is extracted at once
# because asm-sync (below) regenerates all of the disassembly dumps
if [ ! -f "orig/KKIIDDZZ.BNS" ] || [ ! -f "orig/SCES_015.64" ]; then
    echo "== extracting original images from disc =="
    $APE extract-disc "Ape Escape (Europe)/Ape Escape (Europe).bin" orig --all
fi
if [ ! -f "$ORIG" ]; then
    case "$IMAGE" in
        # a KKIIDDZZ.BNS overlay is not a file on the disc: it is one of ~50
        # sector-aligned blobs inside the container, carved out at the load
        # address `ape.py bns-segments` recovered for it
        bns.*) echo "== carving $IMAGE out of KKIIDDZZ.BNS =="
               $APE bns-carve --image "$IMAGE" ;;
        *)     echo "== extracting original images from disc =="
               $APE extract-disc "Ape Escape (Europe)/Ape Escape (Europe).bin" orig --all ;;
    esac
fi
# the asm/ dumps are the game disassembled, so they are not in git: asm-sync
# generates each from orig/ and its committed tools/data/asm_layout/<key>.txt, and
# captures any hand edit to a dump's structure back into the layout
$APE asm-sync

rm -rf "$OUT/gen" "$OUT/obj"
mkdir -p "$OUT/gen" "$OUT/obj"

# 1. C -> asm, one cc1 run + assembler pipeline per unit. A unit is usually one
# function (<Name>_<ADDR>.c) but may define several (a multi-function file),
# and gen-link places each function at the address in its own
# name. A file whose functions need different configs is compiled once per
# config (ape.py units writes the parts, <stem>.v1.c ..., to $OUT/gen). Unit
# basenames are unique per image (cc-config refuses a duplicate), so the flat
# $OUT/gen intermediates cannot collide.
# cc-config is read once (it parses 800.s) into a lookup file; bash 3.2 on macOS
# has no associative arrays, so build.sh looks each unit up with awk.
$APE cc-config > "$OUT/gen/ccconfig.txt"
$APE cc-config --assembler > "$OUT/gen/asconfig.txt"
# src/ has one directory per code image on the disc (src/game is the boot EXE,
# the overlays sit beside it -- tools/data/images.json), so the sweep is recursive.
# A loose .c placed directly under src/ is picked up too.
# An image whose src/ directory does not exist is not an error. set -o pipefail
# turns find's "no such directory" into a build failure, so create it rather
# than swallow it.
mkdir -p "$SRC_DIR"
# handwritten assembly units (src/**/*.s, tools/data/handwritten_asm.json) ride the
# same list: no compiler, straight into gen-link as if cc1 had written them
# `<key> <source> <directory of the src/ file>` per compile
$APE units > "$OUT/gen/units.txt"
UNITS=()
KEYS=()             # parallel to UNITS: the unit's key, its object's name (step 3)
ASFLAGS=()          # parallel to UNITS: the per-unit assembler -G (step 3)
while read -r base src srcdir <&3; do
    KEYS+=("$base")
    if [ "${src%.s}" != "$src" ]; then
        cp "$src" "$OUT/gen/$base.mas.s"
        UNITS+=("$OUT/gen/$base.mas.s")
        ASFLAGS+=("-G0")
        continue
    fi
    # set -- splits the config into $1=version, $2..=flags
    set -- $(awk -v b="$base" '$1==b {print; exit}' "$OUT/gen/ccconfig.txt")
    [ $# -ge 3 ] || { echo "error: no compiler config for $base" >&2; exit 1; }
    shift; ver="$1"; shift
    # a pinned compiler (ape.py PINNED_COMPILERS): 2.95.2 is a native
    # gcc-2.95.2-psx like the routed two; psyq4.x is the ORIGINAL PsyQ
    # CC1PSX.EXE through win32emu (psyq-orig/<4.x>/cc1), preprocessed by
    # 2.8.1's cpp, whose output is CRLF -- stripped before any filter sees it
    case "$ver" in
        psyq*) cpp="$APE_TOOLS/gcc-2.8.1-psx/cpp"; cc1="$APE_TOOLS/psyq-orig/${ver#psyq}/cc1" ;;
        *)     cpp="$APE_TOOLS/gcc-$ver-psx/cpp"; cc1="$APE_TOOLS/gcc-$ver-psx/cc1" ;;
    esac
    [ -x "$cc1" ] || { echo "error: $base is pinned to compiler $ver: missing $cc1" >&2; exit 1; }
    "$cpp" ${CPPFLAGS[@]+"${CPPFLAGS[@]}"} -undef -nostdinc \
        -I include -I "$srcdir" "$src" -o "$OUT/gen/$base.i"
    "$cc1" "$@" ${CC1_DEBUG[@]+"${CC1_DEBUG[@]}"} -quiet \
        "$OUT/gen/$base.i" -o "$OUT/gen/$base.cc1.s"
    if [[ "$ver" == psyq* ]]; then
        tr -d '\r' < "$OUT/gen/$base.cc1.s" > "$OUT/gen/$base.lf.s"
        mv "$OUT/gen/$base.lf.s" "$OUT/gen/$base.cc1.s"
    fi
    # get the stabs clear of maspsx before it decides where load-delay nops go
    if [ "$APE_DEBUG" = "1" ]; then
        $APE stabs-fixup --hide < "$OUT/gen/$base.cc1.s" > "$OUT/gen/$base.dbg.s"
        mv "$OUT/gen/$base.dbg.s" "$OUT/gen/$base.cc1.s"
    fi
    # `<family> <-G flag>`: gp-relative units (cc-config's "gp" camp) need the
    # ASSEMBLER's -G8 as much as cc1's -- it is what turns a small extern's
    # `sw $2, sym` into `sw $2, %gp_rel(sym)($gp)`; everything else stays -G0
    # trailing words are per-function pipeline pins (compiler_assignments.json):
    # dbr-epilogue (a -fno-delayed-branch unit's cc1 filter, first),
    # sink-restores (a cc1 filter, next) and expand-div (maspsx only)
    set -- $(awk -v b="$base" '$1==b {print; exit}' "$OUT/gen/asconfig.txt")
    assembler="$2"; asflags="${3:--G0}"; shift $(( $# < 3 ? $# : 3 ))
    pins=" $* "
    ASFLAGS+=("$asflags")
    if [[ "$pins" == *" dbr-epilogue "* ]]; then
        $APE dbr-epilogue < "$OUT/gen/$base.cc1.s" > "$OUT/gen/$base.dbr.s"
        mv "$OUT/gen/$base.dbr.s" "$OUT/gen/$base.cc1.s"
    fi
    if [[ "$pins" == *" sink-restores "* ]]; then
        $APE sink-restores < "$OUT/gen/$base.cc1.s" > "$OUT/gen/$base.sink.s"
        mv "$OUT/gen/$base.sink.s" "$OUT/gen/$base.cc1.s"
    fi
    # the -ep families (maspsx-ep, gas-ep): the epilogue left to the
    # assembler (ape.py reorder-epilogue), then the named pipeline
    if [ "$assembler" = "maspsx-ep" ] || [ "$assembler" = "gas-ep" ]; then
        $APE reorder-epilogue < "$OUT/gen/$base.cc1.s" > "$OUT/gen/$base.ep.s"
        mv "$OUT/gen/$base.ep.s" "$OUT/gen/$base.cc1.s"
        assembler="${assembler%-ep}"
    fi
    if [ "$assembler" = "gas" ]; then
        # --gp: a -G8 unit's stores to unsized symbols (ape.py _expand_gp_sym_stores)
        gas_g=(); [ "$asflags" = "-G8" ] && gas_g=(--gp)
        $APE expand-macros ${gas_g[@]+"${gas_g[@]}"} < "$OUT/gen/$base.cc1.s" > "$OUT/gen/$base.mas.s"
    elif [ "$assembler" = "maspsx" ]; then
        # `< /dev/null` is load-bearing: maspsx reads stdin, so with a stdin it
        # cannot see the end of (build.sh spawned as a subprocess by another
        # program) it blocks forever on the first 2.7.2 unit; interactively
        # stdin is already at EOF.
        # a gp unit needs its small-data macros left for the assembler's -G8;
        # maspsx otherwise expands them as if -G0 (see cc-config's "gp" camp)
        maspsx_g=(); [ "$asflags" = "-G8" ] && maspsx_g=(--dont-force-G0)
        # expand-div: ASPSX's div macro with its zero trap and the nop after
        # mflo -- absent from main's originals, present in some of mini3's
        if [[ "$pins" == *" expand-div "* ]]; then maspsx_g+=(--expand-div); fi
        "$PY312" "$MASPSX" --aspsx-version=2.79 ${maspsx_g[@]+"${maspsx_g[@]}"} "$OUT/gen/$base.cc1.s" < /dev/null > "$OUT/gen/$base.mx.s"
        # maspsx puts a load-delay nop after a label; outside mini1/mini2
        # (images.json load_nop_after_label) the original put it before
        $APE maspsx-label-nop < "$OUT/gen/$base.mx.s" > "$OUT/gen/$base.mas.s"
    else
        echo "error: unknown assembler for $base: $assembler" >&2
        exit 1
    fi
    # no strip-coff-debug here: -gstabs+ emits no COFF records, and that filter
    # also drops the $LM<n> line labels, which stabs line numbers point at
    UNITS+=("$OUT/gen/$base.mas.s")
done 3< "$OUT/gen/units.txt"

# 2. generate split asm + linker script (drops C-matched functions from 800.s)
# bash 3.2 + set -u: an empty array must be guarded. An image with no C
# matches yet (every overlay today) links entirely from asm.
$APE gen-link ${UNITS[@]+"${UNITS[@]}"}

# 3. assemble
# gen-link copies the PS-EXE header verbatim from the original EXE
HEADER_S="$OUT/gen/header.s"
"$AS" -EL -march=r3000 -G0 -I include -o "$OUT/obj/header.o" "$HEADER_S"
# the dump contains data disassembled as MIPS III-looking instructions, so it
# needs a laxer -march and warnings silenced; the final hash verifies every byte
"$AS" -EL -march=mips3 -G0 -W -I include -o "$OUT/obj/800_split.o" "$OUT/gen/800_split.s"
# Psy-Q library modules relinked from the SDK's own objects (gen-link emits
# this only when tools/data/psyq_link.json and the SDK libs are present)
if [ -f "$OUT/gen/psyq_split.s" ]; then
    "$AS" -EL -march=r3000 -G0 -I include -o "$OUT/obj/psyq_split.o" "$OUT/gen/psyq_split.s"
fi
i=0
for base in ${KEYS[@]+"${KEYS[@]}"}; do
    unit="$OUT/gen/${base}_split.s"
    asflags="${ASFLAGS[$i]}"; i=$((i + 1))
    # stabs has to be lifted out of the instruction stream before it reaches the
    # assembler, or the line stabs cost delay slots and functions grow -- see the
    # subcommand's note. After gen-link, so it also covers what gen-link emits.
    if [ "$APE_DEBUG" = "1" ]; then
        $APE stabs-fixup --show < "$unit" > "$OUT/gen/${base}_split.dbg.s"
        unit="$OUT/gen/${base}_split.dbg.s"
        if [ "$base" = "ingame" ]; then
            sed 's/jal[[:space:]]*DebugMenu_Run_8007D590/jal 0x8005ECCC/g' \
                "$unit" > "$unit.patched"
            mv "$unit.patched" "$unit"
        fi
    fi
    "$AS" -EL -march=r3000 "$asflags" -I include -o "$OUT/obj/$base.o" "$unit"
done

if [ "$APE_DEBUG" = "1" ]; then
    "$AS" -EL -march=r3000 -G0 -I include -o "$OUT/obj/debug_menu_hook.o" tools/debug_menu_hook.s
fi

# 4. link + flatten to PS-EXE (out-of-image references are synthesized from
# their address-encoding names: hardware regs, overlays, junk jal targets)
"$NM" "$OUT"/obj/*.o | $APE gen-undefined > "$OUT/gen/undefined.ld"
if [ "$APE_DEBUG" = "1" ]; then
    python3 - <<'PY'
from pathlib import Path
link = Path("build/debug/gen/link.ld")
text = link.read_text()
needle = "{ build/debug/obj/hud.o(.text.Pad_DebugGraph_8005ECCC) }"
replace = "{ build/debug/obj/debug_menu_hook.o(.t_8005ECCC) }"
if needle not in text:
    raise SystemExit("Pad_DebugGraph_8005ECCC linker section not found")
text = text.replace(needle, replace, 1)
text = text.replace("/DISCARD/ : { *(.text)", "/DISCARD/ : { *(.text) *(.text.Pad_DebugGraph_8005ECCC)", 1)
link.write_text(text)
PY
fi
"$LD" -EL -T "$OUT/gen/link.ld" --entry="$ENTRY" -o "$ELF"
"$OBJCOPY" -O binary "$ELF" "$OUT/$ORIG_FILE"

# 5. verify
if [ "$APE_DEBUG" = "1" ]; then
    echo "DEBUG  $OUT/$ORIG_FILE linked with the in-game controller chord"
    sha1sum "$OUT/$ORIG_FILE"
else
    $APE report-diff "$OUT/$ORIG_FILE" "$ORIG" "$OUT/gen/map.json"
fi
