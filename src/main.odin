// ve - a small vim-style editor written in Odin.
// Vé is one of Odin's brothers; the name is two keys, like vi.
package ve

import "base:runtime"
import "core:fmt"
@(require) import "core:mem"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "term"

VERSION :: "0.1.0"

USAGE :: `ve - a vim-style editor written in Odin

usage: ve [options] [file]

  -t, --theme FILE   load a theme (.json, .yml/.yaml or .scm)
  -c CMD             run an ex command after loading, e.g. -c 'set rnu'
  +N                 start on line N
  -h, --help         show this help
  -v, --version      show the version

Themes are looked up in this order: --theme, $VE_THEME, then
$XDG_CONFIG_HOME/ve/theme.{scm,yml,yaml,json} (~/.config/ve/...).
Without one, the built-in theme is used.
`

main :: proc() {
	when ODIN_DEBUG {
		// debug builds report leaked allocations on exit
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, context.allocator)
		context.allocator = mem.tracking_allocator(&track)
		defer {
			for _, leak in track.allocation_map do fmt.eprintfln("leak: %v bytes at %v", leak.size, leak.location)
			mem.tracking_allocator_destroy(&track)
		}
	}
	run()
}

run :: proc() {
	args := os.args[1:]
	path, theme_arg: string
	start_line := 0
	commands := make([dynamic]string)
	defer delete(commands)

	for i := 0; i < len(args); i += 1 {
		a := args[i]
		switch {
		case a == "-h" || a == "--help":
			fmt.print(USAGE)
			return
		case a == "-v" || a == "--version":
			fmt.println("ve", VERSION)
			return
		case a == "-t" || a == "--theme":
			if i + 1 >= len(args) do fail("%s needs a file", a)
			i += 1
			theme_arg = args[i]
		case strings.has_prefix(a, "--theme="):
			theme_arg = a[len("--theme="):]
		case a == "-c":
			if i + 1 >= len(args) do fail("-c needs a command")
			i += 1
			append(&commands, args[i])
		case len(a) > 1 && a[0] == '+':
			n := 0
			for ch in a[1:] {
				if ch < '0' || ch > '9' do fail("bad line number: %s", a)
				n = n * 10 + int(ch - '0')
			}
			start_line = n
		case len(a) > 1 && a[0] == '-' && a != "--":
			fail("unknown option: %s (try --help)", a)
		case:
			if path != "" do fail("ve edits one file at a time")
			path = a
		}
	}

	if !posix.isatty(term.STDIN) || !posix.isatty(term.STDOUT) {
		fail("ve needs a terminal")
	}

	e := new(Editor)
	editor_init(e)
	defer {
		editor_destroy(e)
		free(e)
	}

	pick_theme(e, theme_arg)
	if path != "" do open_file(e, path)
	e.intro = path == ""
	if start_line > 0 {
		set_cursor(e, {clamp(start_line - 1, 0, line_count(&e.buf) - 1), 0})
		e.cur.col = first_nonblank(cur_line(e))
	}

	if !term.enter() do fail("could not put the terminal in raw mode")
	defer term.leave()
	// make sure a crash never leaves the terminal in raw mode
	context.assertion_failure_proc = proc(prefix, message: string, loc: runtime.Source_Code_Location) -> ! {
		term.leave()
		runtime.default_assertion_failure_proc(prefix, message, loc)
	}

	term.screen_init(&e.screen)
	defer term.screen_destroy(&e.screen)

	for c in commands do ex_run(e, c)

	for !e.quit {
		render(e)
		k, ok := term.read_key(500)
		if !ok do continue
		// handle everything already typed (or pasted) before redrawing
		for budget := 0; ok && budget < 4096 && !e.quit; budget += 1 {
			if k.kind == .Char && k.ctrl && k.r == 'z' && e.mode == .Normal && len(e.pending) == 0 {
				suspend(e)
			} else {
				handle_key(e, k)
			}
			k, ok = term.read_key(0)
		}
		free_all(context.temp_allocator)
	}
}

// pick_theme: --theme, then $VE_THEME, then the config directory.
pick_theme :: proc(e: ^Editor, arg: string) {
	if arg != "" {
		load_theme(e, arg)
		return
	}
	if env := os.get_env("VE_THEME", context.temp_allocator); env != "" {
		load_theme(e, env)
		return
	}
	dir, err := os.user_config_dir(context.temp_allocator)
	if err != nil do return
	for name in ([]string{"theme.scm", "theme.yml", "theme.yaml", "theme.json"}) {
		p := strings.concatenate({dir, "/ve/", name}, context.temp_allocator)
		if os.exists(p) {
			load_theme(e, p)
			return
		}
	}
}

// suspend implements Ctrl-Z: give the terminal back to the shell until `fg`.
suspend :: proc(e: ^Editor) {
	term.leave()
	posix.kill(posix.getpid(), .SIGTSTP)
	term.enter()
	e.screen.full_redraw = true
}

fail :: proc(format: string, args: ..any) -> ! {
	fmt.eprintf("ve: ")
	fmt.eprintfln(format, ..args)
	os.exit(1)
}
