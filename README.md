# Ape Escape Decompilation

The source code of **Ape Escape** (PlayStation, Europe, SCES-01564), rebuilt in C.

This is a complete decompilation, made for preservation and study. Every function on the disc is accounted for:
the game's own code is written in C that compiles back into the **exact same bytes** as the original, and the
build checks every image byte for byte. The Psy-Q library code is linked from the SDK when you have it, and
assembled from the disassembly when you don't. Six functions stay handwritten assembly, because no compiler
produces their instructions.

The game's disc, graphics, music and levels are not included: you need your own copy of the game. The source does
contain the small tables, text and debug fonts that were part of the original program's code.

This is an unofficial fan project.

## Progress

<!-- progress-grid:begin -->
![Decompilation progress](.github/progress/progress.svg)

| file | what it is | functions | decompiled | Psy-Q SDK in C | Psy-Q SDK | handwritten asm | done |
|---|---|---|---|---|---|---|---|
| [`SCES_015.64`](.github/progress/main.md) | Main game executable | 1,908 | 1,472 | 0 | 435 | 1 | **100.0%** |
| [`KKIIDDZZ.BNS`](.github/progress/bns.md) | Stages, menus and other game modes | 2,204 | 2,162 | 0 | 38 | 4 | **100.0%** |
| [`MINI1.EXE`](.github/progress/mini1.md) | Ski Kidz Racing minigame | 395 | 202 | 0 | 193 | 0 | **100.0%** |
| [`MINI2.EXE`](.github/progress/mini2.md) | Specter Boxing minigame | 399 | 216 | 0 | 183 | 0 | **100.0%** |
| [`MINI3.EXE`](.github/progress/mini3.md) | Banana dance minigame (not launched by the PAL game) | 308 | 81 | 138 | 88 | 1 | **100.0%** |
| **whole disc** | | **5,214** | **4,133** | **138** | **937** | **6** | **100.0%** |

<!-- progress-grid:end -->

### Names

How each name was settled: by testing it in the running game, from the Psy-Q SDK or the developers' own text, or from
the code.

<!-- verified:begin -->
![Names verified](.github/progress/verified.svg)

| names | proven in game | outside source | proven by code | seen running | code reading only | unnamed | verified | never referenced |
|---|---|---|---|---|---|---|---|---|
| functions | 990 | 1,133 | 3,188 | 3 | 0 | 8 | **99.7%** | – |
| struct fields | 69 | 416 | 2,300 | 0 | 10 | 103 | **96.1%** | 361 |
| globals | 235 | 13 | 2,259 | 0 | 3 | 229 | **91.5%** | – |
<!-- verified:end -->

## What you need

- macOS or Linux. On Linux the old compilers are 32-bit x86 programs: any x86-64 Linux runs them; on ARM Linux,
  install `qemu-user-static` first.
- The basics:
  - macOS: `xcode-select --install`
  - Debian/Ubuntu: `sudo apt install git curl python3 build-essential zlib1g-dev xz-utils m4`
- Your own PAL disc of Ape Escape, dumped as BIN/CUE.

## Add your game

Put the dump in a folder called `Ape Escape (Europe)` at the top of the repository:

```
Ape Escape (Europe)/
├── Ape Escape (Europe).bin
└── Ape Escape (Europe).cue
```

The `.bin` should have this SHA-1: `abe619ea253b6af1ceee54d31499f0db2919915d`. The folder is ignored by git.

## Install the tools (one time)

```sh
bash tools/setup_toolchain.sh
```

This installs the old PlayStation compilers, a MIPS assembler and linker, a disassembler and a MIPS debugger into
`~/ape-tools` (set `APE_TOOLS` to use another folder, for this script and for `build.sh`). It needs no `sudo`, takes
5 to 15 minutes (most of it building binutils and gdb) and about 300 MB. Every download is pinned to an exact
version and checked against a hash before it is used.

## Build

```sh
bash build.sh all
```

The first build extracts the game's code from your disc into `orig/` and disassembles it into `asm/`; then it
compiles every C file, links each code image and compares it with the original. It ends with:

```
every image is byte-identical
```

`bash build.sh` builds the main executable only; `bash build.sh mini1` (or `mini2`, `mini3`, `bns.<OFFSET>`) builds
one other image. Each build compares its output with the original disc file and with the retail hashes in
`tools/data/image_hashes.json`, and fails on any byte that differs. `python3 tools/ape.py image-hashes` checks your disc
dump and the files extracted from it against the same record.

The Psy-Q SDK is not included. Without it, its library code is assembled from the disassembly, and the result
is still byte-identical. If you have the Psy-Q 4.5 SDK, put its `LIB` folder at `~/ape-tools/psyq/v45/LIB` (or set
`PSYQ_LIBS`) and the build links the SDK's own objects instead.

## Play it

For the normal, byte-identical main executable:

```sh
bash tools/run.sh
```

This copies your disc into `build/Recomp Ape Escape (Europe)/` with the rebuilt executable in place of the original,
and opens [PCSX-Redux](https://github.com/grumpycoders/pcsx-redux) with the rebuilt disc automatically loaded and
running (on macOS, `/Applications/PCSX-Redux.app`; set `REDUX` if it lives elsewhere). On Linux, set `REDUX` to a
PCSX-Redux executable or AppImage if it is not on `PATH`. Linux launches stay attached to the terminal task so Redux
startup errors remain visible.

To make the normal disc copy without starting the emulator:

```sh
python3 tools/ape.py build-disc
```

The PAL disc is copy-protected (LibCrypt): keep the dump's `.sbi` file in the `Ape Escape (Europe)` folder.

## VS Code and debugging

Open the folder in VS Code with the C/C++ extension (`ms-vscode.cpptools`).

- <kbd>Cmd/Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>B</kbd>: **PS1: Build all images**. Builds and verifies every image; no
  emulator is started.
- **PS1: Run in PCSX-Redux**: builds the normal executable, creates the normal disc copy, and starts PCSX-Redux.
- **PS1: Run debug build with developer menu**: builds `build/debug/SCES_015.64`, creates a modified disc copy, and
  starts PCSX-Redux. Hold L2 + R2 and press Select during gameplay to open the developer menu.
- <kbd>F5</kbd>: **PS1: Ape Escape source debugger**. Builds debug symbols, creates the modified debug disc copy,
  starts PCSX-Redux's GDB server, and attaches GDB.

The source debugger uses `build/debug/ape-debug.elf` and port `3333`. Set `REDUX` or `GDB` if those tools are not
discoverable automatically. From a terminal:

```sh
APE_DEBUG=1 bash build.sh
bash tools/debug.sh --server
gdb -q -readnow build/debug/ape-debug.elf \
  -ex 'set architecture mips:3000' \
  -ex 'target remote localhost:3333'
```

If port `3333` is already in use, stop the existing Redux process before starting the source debugger again.

### In-game developer menu

The **PS1: Run debug build with developer menu** VS Code task builds `build/debug/SCES_015.64`, injects it into a
playable disc copy, and starts PCSX-Redux. While gameplay is active, hold **L2 + R2** and press **Select** to open
the developer menu. Use the D-pad to navigate, Left/Right to change values, R1 for larger steps, R2 to restore the
selected value, and Circle/Square/Start to open submenus or activate actions.

Menu entries are live-room/debug controls, not a universal cheats panel. Some values only become meaningful after a
room, monkey, enemy, or gameplay mode has initialized them:

- **MON PRM**'s `Param ID` targets a live radar-target/monkey slot; it may have no valid target in the hub or with no
  monkeys nearby.
- **ZAKO** controls also depend on the current room and active enemy spawns.
- **MON xN** and **MON COL** depend on the room's initialized monkey and color state.
- **KAKERU**, **SOUND**, and **COLTEST** expose movement, audio, and collision test variables and may produce
  unintended movement or crashes if changed outside reasonable values.

Change one value at a time, use R2 to restore it, and close the menu with Cross or Select before testing gameplay.
Unexpected freezes or invalid selections are most likely state-dependent; reload the stage or restart the debug build
before continuing.

### Linux/AppImage configuration

If PCSX-Redux is not on `PATH`, set it explicitly:

```sh
export REDUX=/absolute/path/to/PCSX-Redux-HEAD-x86_64.AppImage
bash tools/run.sh
```

The launch scripts set `APPIMAGE_EXTRACT_AND_RUN=1` for AppImages automatically. On Linux, `tools/debug.sh` also
prefers the pinned MIPS GDB, then `gdb-multiarch`, then the system `gdb`. Set `GDB` to override the chosen executable.

## Where things are

| Folder | What it holds |
|---|---|
| `src/game/` | The main executable `SCES_015.64`: the engine, by subsystem (`player/`, `monkeys/`, `enemies/`, `camera/`, `collision/`, `ui/`, `sound/` ...) |
| `src/overlays/` | The 50 code blocks loaded from `KKIIDDZZ.BNS`: the title, menus, cutscenes and each stage's room code, one folder each |
| `src/minigames/` | The three minigame executables: `ski_kidz_racing/` (MINI1), `specter_boxing/` (MINI2), `banana/` (MINI3, which the PAL game never launches) |
| `include/` | The shared headers: structs, constants, and the Psy-Q library declarations |
| `tools/` | `setup_toolchain.sh`, `run.sh` and `debug.sh` are the scripts to run; `ape.py` is the build's helper, and `data/` and `toolchain/` hold what it and the installer read |
| `.vscode/` | Build, run and debug tasks |

A file named after a function (`Ski_PlayBGM_8011E9FC.c`) holds that one function. A file with a plain name
(`camera.c`, `dark_ruins.c`) holds a whole run of functions
in their original order: one of the developers' original source files, recovered from how the linker laid them out.
Its header says what it covers and how it was told apart.

Spotted a wrong name or comment? Please open an issue with what you saw.
