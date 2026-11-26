<p align="center"><img src="assets/banner.svg" alt="ve - a vim-style editor written in Odin" width="100%"></p>

# ve

A small vim-style modal editor written in Odin, with its own terminal layer and
themes you can write in JSON, YAML or Scheme.

The name: Vé is one of Odin's two brothers in Norse myth, and `ve` is two keys
to type, just like `vi`.

- About 5,000 lines of Odin, no dependencies beyond Odin's `core` library
- Own terminal layer: raw mode, key decoding, a diffed cell grid flushed in
  one write per frame, true color
- Behaves like vim: 122 editing scenarios are run through both ve and real vim
  and must produce byte-identical files (`test/drive.py`)

## Build

Requires Odin `dev-2026-11a` (or newer) on Linux, macOS or a BSD.

```sh
./build.sh            # -> ./ve
./build.sh install    # copies it to ~/.local/bin
./build.sh debug      # -> ./ve-debug, reports leaked allocations on exit
./build.sh test       # theme tests + vim comparison suite (needs vim, python3, pyte)
```

## Use

Start `ve` with no file to see the intro screen, as in vim.

```
ve [file]
ve +42 file              start on line 42
ve -t mytheme.scm file   use a theme
ve -c 'set rnu' file     run ex commands at startup
```

## What works

**Modes:** normal, insert, visual (`v`), visual line (`V`), command line (`:` `/` `?`).

**Motions** (all take counts): `h j k l` `w b e ge W B E` `0 ^ $ |` `gg G`
`f t F T ; ,` `%` `{ }` `H M L` `n N * #` `+ - Enter`, plus the arrow,
Home, End and Page keys.

**Operators:** `d c y > <` with any motion or text object, and doubled for
whole lines (`dd cc yy >> <<`). Vim's special cases are kept: `cw` acts like
`ce`, `dw` stops at the end of the line, and an exclusive motion ending in
column 0 becomes linewise.

**Text objects:** `iw aw iW aW` `i" a" i' a' i` a`` `i( a( ib` `i{ a{ iB`
`i[ a[` `i< a<` `ip ap`. If the cursor isn't inside a pair, the next pair
on the line is used (as in vim 9).

**Commands:** `x X D C s S Y p P J r ~ u Ctrl-R .` `i a I A o O`
`zz zt zb` `Ctrl-D/U/F/B/E/Y` `Ctrl-G` `ZZ ZQ` `Ctrl-Z` (suspend).
- **Dot repeat** (`.`) replays the whole last change, including the text typed
  in insert mode, and takes a new count.
- **Registers:** `"a`–`"z`. Uppercase appends. `"0` holds the last yank and
  `"_` discards. `"+` copies to the system clipboard through the terminal
  (OSC 52); `"+p` pastes the unnamed register.

**Visual mode:** motions and text objects extend the selection. Selections
accept `d x c s y > < ~ u U J r p P o`, and `:` acts on the selected lines.

**Insert mode:** auto-indent, `Ctrl-W` `Ctrl-U` `Backspace` `Delete` and the
arrow keys. A count repeats what you typed (`3ihi<Esc>`). A closing bracket
typed on an otherwise blank line is outdented one level.

**Search:** `/` and `?` move the cursor to the match as you type. Matches
are highlighted; `ignorecase` and `smartcase` are on by default. Patterns use
Odin's regex syntax, which is close to vim's `\v` mode: `( ) | + ? {n,m}`
`\b \d \w \s`. A pattern that isn't valid regex is matched as plain text.

**Ex commands:**

| command | |
|---|---|
| `:w [file]` `:q[!]` `:wq` `:x` `ZZ` | write and quit |
| `:e[!] [file]` | open a file, or reload the current one with `:e!` |
| `:[range]s/pat/rep/[giI]` | `&` and `\1`–`\9` insert matched text, `\n` inserts a line break |
| `:[range]d [x]` `:[range]y [x]` | delete or yank lines into a register |
| `:[range]>` `:[range]<` `:[range]j` | shift or join lines |
| `:N` | go to line N |
| `:set …` | `nu rnu et ai ic scs hls cul syntax`, `ts= sw= so=`, `no…`, `opt!` toggles, `opt?` shows |
| `:noh` | hide search highlighting |
| `:theme [file]` | load a theme, or reload the current one |
| `:syntax on/off` | turn highlighting on or off |
| `:reg` | show registers |
| `:intro` | show the start screen again |

Ranges: `%`, `N`, `.`, `$`, `'<`, `'>`, `+N`, `-N` and `a,b`.

**Syntax highlighting:** Odin, Zig, C/C++, Go, Rust, Python,
JavaScript/TypeScript, Lua, Scheme/Lisp, shell, JSON and YAML/TOML. Each
language is one table entry in `src/syntax.odin`.

## Themes

A theme is a **palette** (any named hex colors, at any depth) plus an optional
**`roles`** section that says which palette color each part of the editor uses.
Anything you leave out gets a default, so a plain 16-color terminal palette
is already a complete theme. Missing `ink1`, `ink2`, `ink3` and `comment`
are blended from your background and foreground.

ve looks for a theme in this order:
1. `--theme FILE`
2. `$VE_THEME`
3. `~/.config/ve/theme.scm`, `theme.yml`, `theme.yaml` or `theme.json` (in `$XDG_CONFIG_HOME` if set)
4. the built-in theme, compiled from `themes/moo.yml`

Run `:theme` to reload the current file after editing it, or `:theme path`
to switch.

The same theme in all three formats (complete versions are in `themes/`):

```yaml
special:
    background: "#1b1e2c"
    foreground: "#bfbcb7"
colors:
    color13: "#7A5470"  # mauve
surface:
    ink2: "#2B2F42"
roles:
    keyword: color13    # a palette name...
    search: "#8F7548"   # ...or a hex color
```

```json
{ "special": { "background": "#1b1e2c" },
  "colors":  { "color13": "#7A5470" },
  "roles":   { "keyword": "color13" } }
```

```scheme
;; Read as data, never evaluated. Use (name value), (name . value),
;; alists, or (define name value).
(theme
  (special (background "#1b1e2c") (foreground "#bfbcb7"))
  (colors  (color13 . "#7A5470"))
  (roles   (keyword color13)          ; bare symbol = palette name
           (search "#8F7548")))

;; also fine:
(define surface '((ink1 . "#232637") (ink2 . "#2B2F42")))
```

Files from pywal-style generators load as-is. Extra keys such as `wallpaper`
and `alpha` are ignored.

### Roles and their defaults

Role names are case-insensitive, and `_` and `-` are ignored, so
`line_number`, `line-number` and `LineNumber` are the same role.

| role | default | role | default |
|---|---|---|---|
| background | background | comment | comment |
| foreground | foreground | keyword | color13 |
| cursor | cursor | type | color11 |
| panel (status bar) | ink1 | string | color10 |
| panel_text | foreground | number | color9 |
| current_line | ink2 | constant | color9 |
| selection | ink2 | function | color12 |
| border (`~` lines) | ink3 | operator | color8 |
| line_number | comment | search | color3 |
| line_number_current | color8 | error | color5 |
| mode_normal | color4 | warning | color3 |
| mode_insert | color10 | message | foreground |
| mode_visual | color13 | mode_command | color3 |
| mode_text | background | | |

A role can also be set to `none`, which uses the terminal's own color.

## Layout

```
src/
  term/       terminal layer - knows nothing about editing
    term.odin     raw mode, size, writes
    input.odin    bytes -> keys (escape sequences, UTF-8, Alt)
    screen.odin   cell grid, diffed redraw, SGR/true color
  theme/      theme loading - knows nothing about terminals
    tree.odin     the one tree all formats parse into
    json.odin  yaml.odin  scheme.odin
    theme.odin    palette -> roles, defaults, hex parsing
  buffer.odin  lines, insert/delete primitives, undo/redo, file I/O
  text.odin    UTF-8 columns, character classes, display width
  editor.odin  editor state, key dispatch, insert mode, registers
  normal.odin  normal/visual command parser and operators
  motion.odin  motions and text objects
  search.odin  / ? n N * #
  ex.odin      : command line, ex commands, :s, :set, :theme
  syntax.odin  table-driven highlighter
  render.odin  draws the editor onto the cell grid
  main.odin    arguments, theme lookup, main loop
themes/        moo.yml (built in), moo.json, moo.scm
assets/        logo.svg, banner.svg
test/          drive.py (vim comparison), themetest/, theme fixtures
```

All edits go through two buffer primitives, `insert_text` and
`delete_range`. That one choice is what keeps undo, redo and dot repeat small.

## Not (yet) in ve

- Multiple buffers or windows
- Macros (`q`) and marks other than `'<` and `'>`
- Visual block mode, `:g`, and the `gu`/`gU`/`g~` operators (`~`, `u` and `U`
  work in visual mode)
- `Ctrl-A`/`Ctrl-X`, line wrapping (long lines scroll sideways), and
  persistent undo
- Pasting from the system clipboard: OSC 52 can copy, but terminals don't let
  programs read the clipboard back
- Vim's own regex dialect: `\(…\)` groups and `\{-}` aren't supported, so use
  the `\v`-style forms

The undo/redo model and the command parser are designed so that macros and
more operators can be added without restructuring.
