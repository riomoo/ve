package ve

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:text/regex"
import "theme"

// ---------------------------------------------------------------- command line

start_cmdline :: proc(e: ^Editor, prefix: rune, initial: string) {
	e.mode = .Command
	e.cmd_prefix = prefix
	clear(&e.cmdline)
	append(&e.cmdline, initial)
	e.cmd_origin = e.cur
	e.history_idx = len(e.cmd_history)
	delete(e.message)
	e.message = ""
}

@(private = "file")
cancel_cmdline :: proc(e: ^Editor) {
	if e.cmd_prefix != ':' do e.cur = e.cmd_origin
	e.mode = .Normal
	clamp_cursor(e)
}

command_rune :: proc(e: ^Editor, r: rune) {
	switch r {
	case K_ESC, ctrl('c'):
		cancel_cmdline(e)
		return
	case K_ENTER, ctrl('j'):
		text := strings.clone(string(e.cmdline[:]), context.temp_allocator)
		prefix := e.cmd_prefix
		e.mode = .Normal
		if len(text) > 0 {
			append(&e.cmd_history, strings.concatenate({fmt.tprint(prefix), text}))
		}
		if prefix == ':' {
			e.buf.cursor_hint = e.cur
			ex_run(e, text)
			undo_commit(&e.buf)
		} else {
			finish_search_prompt(e, text, prefix == '/')
		}
		return
	case K_BS, ctrl('h'):
		if len(e.cmdline) == 0 {
			cancel_cmdline(e)
			return
		}
		s := string(e.cmdline[:])
		resize(&e.cmdline, prev_col(s, len(s)))
	case ctrl('u'):
		clear(&e.cmdline)
	case ctrl('w'):
		s := string(e.cmdline[:])
		c := len(s)
		for c > 0 && s[c - 1] == ' ' do c -= 1
		for c > 0 && s[c - 1] != ' ' && s[c - 1] != '/' do c -= 1
		resize(&e.cmdline, c)
	case K_UP, K_DOWN, ctrl('p'), ctrl('n'):
		dir := (r == K_UP || r == ctrl('p')) ? -1 : 1
		i := e.history_idx
		for {
			i += dir
			if i < 0 do return
			if i >= len(e.cmd_history) {
				e.history_idx = len(e.cmd_history)
				clear(&e.cmdline)
				break
			}
			h := e.cmd_history[i]
			if len(h) > 0 && rune(h[0]) == e.cmd_prefix {
				e.history_idx = i
				clear(&e.cmdline)
				append(&e.cmdline, h[1:])
				break
			}
		}
	case:
		if r < 0x20 && r != K_TAB do return
		if r >= 0xe000 && r <= 0xe0ff do return
		buf, n := encode_rune(r)
		append(&e.cmdline, ..buf[:n])
	}

	// incremental search: preview the match while typing
	if e.cmd_prefix != ':' && len(e.cmdline) > 0 {
		saved := e.search.forward
		search_set(e, string(e.cmdline[:]), e.cmd_prefix == '/')
		e.search.forward = saved
		if p, ok, _ := search_from(e, e.cmd_origin, e.cmd_prefix == '/'); ok {
			e.cur = p
		} else {
			e.cur = e.cmd_origin
		}
	}
}

@(private = "file")
finish_search_prompt :: proc(e: ^Editor, text: string, forward: bool) {
	e.cur = e.cmd_origin
	if len(text) > 0 {
		search_set(e, text, forward)
	} else {
		e.search.forward = forward
		if len(e.search.pattern) > 0 do search_compile(e)
	}
	if p, ok := search_repeat(e, forward, 1); ok do set_cursor(e, p)
}

// ---------------------------------------------------------------- ex commands

Ex_Command :: struct {
	name:   string,
	minlen: int, // shortest accepted abbreviation
}

@(rodata)
EX_COMMANDS := [?]Ex_Command {
	{"write", 1},
	{"quit", 1},
	{"wq", 2},
	{"xit", 1},
	{"exit", 3},
	{"qall", 2},
	{"wall", 2},
	{"wqall", 3},
	{"xall", 2},
	{"edit", 1},
	{"substitute", 1},
	{"delete", 1},
	{"yank", 1},
	{"join", 1},
	{"set", 2},
	{"nohlsearch", 3},
	{"theme", 2},
	{"syntax", 2},
	{"help", 1},
	{"registers", 3},
	{"intro", 3},
}

ex_run :: proc(e: ^Editor, input: string) {
	b := &e.buf
	text := strings.trim_space(input)
	text = strings.trim_left(text, ":")
	if len(text) == 0 do return

	// --- range
	pos := 0
	line1, line2 := e.cur.line, e.cur.line
	has_range := false
	if pos < len(text) && text[pos] == '%' {
		line1, line2 = 0, line_count(b) - 1
		has_range = true
		pos += 1
	} else {
		a, ok, n := parse_address(e, text[pos:])
		if !ok && n < 0 do return
		if ok {
			line1, line2 = a, a
			has_range = true
			pos += n
			if pos < len(text) && (text[pos] == ',' || text[pos] == ';') {
				pos += 1
				a2, ok2, n2 := parse_address(e, text[pos:])
				if !ok2 && n2 < 0 do return
				if ok2 {
					line2 = a2
					pos += n2
				}
			}
		}
	}
	if line1 > line2 do line1, line2 = line2, line1
	line1 = clamp(line1, 0, line_count(b) - 1)
	line2 = clamp(line2, 0, line_count(b) - 1)

	rest := strings.trim_left_space(text[pos:])
	if len(rest) == 0 {
		if has_range do set_cursor(e, {line2, first_nonblank(line_text(b, line2))})
		return
	}

	// --- command name
	name_end := 0
	for name_end < len(rest) && ((rest[name_end] >= 'a' && rest[name_end] <= 'z') || (rest[name_end] >= 'A' && rest[name_end] <= 'Z')) {
		name_end += 1
	}
	name := rest[:name_end]
	if name_end == 0 && (rest[0] == '>' || rest[0] == '<') {
		name = rest[:1]
		name_end = 1
		for name_end < len(rest) && rest[name_end] == rest[0] do name_end += 1
	}
	bang := name_end < len(rest) && rest[name_end] == '!'
	args_start := name_end + (bang ? 1 : 0)
	raw_args := rest[args_start:]
	args := strings.trim_space(raw_args)

	cmd := name
	for c in EX_COMMANDS {
		if len(name) >= c.minlen && strings.has_prefix(c.name, name) {
			cmd = c.name
			break
		}
	}

	switch cmd {
	case "write", "wall":
		write_file(e, args, bang)
	case "quit", "qall":
		if modified(b) && !bang {
			set_error(e, "No write since last change (add ! to override)")
			return
		}
		e.quit = true
	case "wq", "wqall":
		if write_file(e, args, bang) do e.quit = true
	case "xit", "exit", "xall":
		if !modified(b) || write_file(e, args, bang) do e.quit = true
	case "edit":
		edit_file(e, args, bang)
	case "substitute":
		substitute(e, line1, line2, raw_args)
	case "delete", "yank":
		reg: rune = 0
		if len(args) > 0 && !(args[0] >= '0' && args[0] <= '9') do reg = rune(args[0])
		lines := lines_text(b, line1, line2)
		set_register(e, reg, lines, true, cmd == "yank")
		if cmd == "delete" {
			delete_lines(e, line1, line2)
			set_cursor(e, {min(line1, line_count(b) - 1), 0})
			e.cur.col = first_nonblank(cur_line(e))
		}
	case "join":
		join_lines(e, line1, max(line2 - line1 + 1, 2))
	case ">", "<":
		times := len(name)
		for li in line1 ..= line2 do shift_line(e, li, name[0] == '>', times)
	case "set":
		set_options(e, args)
	case "nohlsearch":
		e.search.hl_on = false
	case "theme":
		load_theme(e, args)
	case "syntax":
		switch args {
		case "off": e.opt.syntax = false
		case "on", "": e.opt.syntax = true
		case: set_error(e, "Usage: :syntax on|off")
		}
	case "registers":
		show_registers(e)
	case "intro":
		e.intro = true
	case "help":
		set_message(e, ":w :q :wq :x :e file :s/pat/rep/g :d :y :> :< :j :set opt :noh :theme [file] :syntax on|off :reg  - see README.md")
	case:
		if n, ok := strconv.parse_int(rest); ok {
			set_cursor(e, {clamp(n - 1, 0, line_count(b) - 1), 0})
			e.cur.col = first_nonblank(cur_line(e))
			return
		}
		set_error(e, "Not an editor command: %s", rest)
	}
}

// parse_address reads one line address: N . $ 'x  with optional +N/-N.
// n < 0 means a malformed address (an error message has been set).
@(private = "file")
parse_address :: proc(e: ^Editor, s: string) -> (line: int, ok: bool, n: int) {
	i := 0
	base := -1
	switch {
	case i < len(s) && s[i] >= '0' && s[i] <= '9':
		v := 0
		for i < len(s) && s[i] >= '0' && s[i] <= '9' {
			v = v * 10 + int(s[i] - '0')
			i += 1
		}
		base = v - 1
	case i < len(s) && s[i] == '.':
		base = e.cur.line
		i += 1
	case i < len(s) && s[i] == '$':
		base = line_count(&e.buf) - 1
		i += 1
	case i + 1 < len(s) && s[i] == '\'':
		switch s[i + 1] {
		case '<': base = e.mark_lt.line
		case '>': base = e.mark_gt.line
		case:
			set_error(e, "Unknown mark '%c", s[i + 1])
			return 0, false, -1
		}
		i += 2
	case i < len(s) && (s[i] == '+' || s[i] == '-'):
		base = e.cur.line
	}
	if base < 0 do return 0, false, 0
	for i < len(s) && (s[i] == '+' || s[i] == '-') {
		sign := s[i] == '+' ? 1 : -1
		i += 1
		v := 0
		digits := false
		for i < len(s) && s[i] >= '0' && s[i] <= '9' {
			v = v * 10 + int(s[i] - '0')
			i += 1
			digits = true
		}
		base += sign * (digits ? v : 1)
	}
	return base, true, i
}

expand_path :: proc(path: string) -> string {
	if strings.has_prefix(path, "~/") || path == "~" {
		home := os.get_env("HOME", context.temp_allocator)
		return strings.concatenate({home, path[1:]}, context.temp_allocator)
	}
	return path
}

@(private = "file")
write_file :: proc(e: ^Editor, arg: string, bang: bool) -> bool {
	b := &e.buf
	path := len(arg) > 0 ? expand_path(arg) : b.path
	if len(path) == 0 {
		set_error(e, "No file name")
		return false
	}
	bytes, err := buffer_save(b, path)
	if err != "" {
		set_error(e, "\"%s\" %s", path, err)
		return false
	}
	if len(b.path) == 0 {
		b.path = strings.clone(path)
		syntax_reset(&e.syntax) // re-detect the language for the new name
	}
	set_message(e, "\"%s\" %dL, %dB written", path, line_count(b), bytes)
	return true
}

@(private = "file")
edit_file :: proc(e: ^Editor, arg: string, bang: bool) {
	b := &e.buf
	if modified(b) && !bang {
		set_error(e, "No write since last change (add ! to override)")
		return
	}
	path := len(arg) > 0 ? expand_path(arg) : b.path
	if len(path) == 0 {
		set_error(e, "No file name")
		return
	}
	open_file(e, path)
}

open_file :: proc(e: ^Editor, path: string) {
	is_new, err := buffer_load(&e.buf, path)
	if err != "" {
		set_error(e, "\"%s\" %s", path, err)
		return
	}
	e.cur = {}
	e.top, e.left = 0, 0
	syntax_reset(&e.syntax)
	if is_new {
		set_message(e, "\"%s\" [New]", path)
	} else {
		set_message(e, "\"%s\" %dL", path, line_count(&e.buf))
	}
}

// ---------------------------------------------------------------- :s

@(private = "file")
substitute :: proc(e: ^Editor, line1, line2: int, spec: string) {
	b := &e.buf
	if len(spec) == 0 {
		set_error(e, "Usage: :s/pattern/replacement/[gi]")
		return
	}
	delim := spec[0]
	parts: [3]string
	part := 0
	start := 1
	i := 1
	for i < len(spec) && part < 2 {
		if spec[i] == '\\' && i + 1 < len(spec) {
			i += 2
			continue
		}
		if spec[i] == delim {
			parts[part] = spec[start:i]
			part += 1
			start = i + 1
		}
		i += 1
	}
	if part == 0 {
		parts[0] = spec[start:]
	} else if part == 1 {
		parts[1] = spec[start:]
	} else {
		parts[2] = spec[start:]
	}
	unescape_delim :: proc(s: string, d: u8) -> string {
		out, _ := strings.replace_all(s, fmt.tprintf("\\%c", d), fmt.tprintf("%c", d), context.temp_allocator)
		return out
	}
	pattern := unescape_delim(parts[0], delim)
	replacement := unescape_delim(parts[1], delim)
	flags := parts[2]

	if len(pattern) == 0 {
		pattern = e.search.pattern
		if len(pattern) == 0 {
			set_error(e, "No previous search pattern")
			return
		}
	}
	global := strings.contains_rune(flags, 'g')
	icase := use_icase(e, pattern)
	if strings.contains_rune(flags, 'i') do icase = true
	if strings.contains_rune(flags, 'I') do icase = false

	re, err := compile_pattern(pattern, icase)
	if err != nil {
		// not a valid regex: match it as plain text, like / does
		re, err = compile_pattern(regex_escape(pattern), icase)
		if err != nil {
			set_error(e, "Invalid pattern: %s", pattern)
			return
		}
	}
	defer regex.destroy_regex(re)
	cap := regex.preallocate_capture()
	defer regex.destroy_capture(cap)
	search_set(e, pattern, true)

	total, lines_changed, last_line := 0, 0, -1
	// bottom-up, so replacements containing newlines don't shift lines we have yet to visit
	for li := line2; li >= line1; li -= 1 {
		line := line_text(b, li)
		sb := strings.builder_make(context.temp_allocator)
		off := 0
		count := 0
		for off <= len(line) {
			if off > 0 && strings.has_prefix(pattern, "^") do break
			_, matched := regex.match_with_preallocated_capture(re, line[off:], &cap)
			if !matched do break
			ms, me := off + cap.pos[0][0], off + cap.pos[0][1]
			strings.write_string(&sb, line[off:ms])
			expand_replacement(&sb, replacement, line[off:], cap)
			count += 1
			if me == ms {
				if ms >= len(line) {
					off = len(line) + 1
					break
				}
				nc := next_col(line, ms)
				strings.write_string(&sb, line[ms:nc])
				off = nc
			} else {
				off = me
			}
			if !global do break
		}
		if count == 0 do continue
		if off <= len(line) do strings.write_string(&sb, line[off:])
		delete_range(b, {li, 0}, {li, len(line)})
		insert_text(b, {li, 0}, strings.to_string(sb))
		total += count
		lines_changed += 1
		if last_line < 0 do last_line = li
	}
	if total == 0 {
		set_error(e, "Pattern not found: %s", pattern)
		return
	}
	set_cursor(e, {last_line, first_nonblank(line_text(b, last_line))})
	if lines_changed > 1 || total > 1 {
		set_message(e, "%d substitution%s on %d line%s", total, total == 1 ? "" : "s", lines_changed, lines_changed == 1 ? "" : "s")
	}
}

// expand_replacement handles & \0-\9 \n \t \\ \& in a :s replacement.
@(private = "file")
expand_replacement :: proc(sb: ^strings.Builder, rep: string, subject: string, cap: regex.Capture) {
	group :: proc(sb: ^strings.Builder, subject: string, cap: regex.Capture, n: int) {
		if n >= len(cap.pos) do return
		s, t := cap.pos[n][0], cap.pos[n][1]
		if s >= 0 && t >= s && t <= len(subject) do strings.write_string(sb, subject[s:t])
	}
	for i := 0; i < len(rep); i += 1 {
		c := rep[i]
		if c == '&' {
			group(sb, subject, cap, 0)
			continue
		}
		if c == '\\' && i + 1 < len(rep) {
			i += 1
			n := rep[i]
			switch n {
			case '0' ..= '9': group(sb, subject, cap, int(n - '0'))
			case 'n', 'r':    strings.write_byte(sb, '\n')
			case 't':         strings.write_byte(sb, '\t')
			case:             strings.write_byte(sb, n)
			}
			continue
		}
		strings.write_byte(sb, c)
	}
}

// ---------------------------------------------------------------- :set

@(private = "file")
set_options :: proc(e: ^Editor, args: string) {
	Bool_Opt :: struct {
		name, short: string,
		ptr:         ^bool,
	}
	Int_Opt :: struct {
		name, short: string,
		ptr:         ^int,
	}
	o := &e.opt
	bools := [?]Bool_Opt {
		{"number", "nu", &o.number},
		{"relativenumber", "rnu", &o.relativenumber},
		{"expandtab", "et", &o.expandtab},
		{"autoindent", "ai", &o.autoindent},
		{"ignorecase", "ic", &o.ignorecase},
		{"smartcase", "scs", &o.smartcase},
		{"hlsearch", "hls", &o.hlsearch},
		{"cursorline", "cul", &o.cursorline},
		{"syntax", "syn", &o.syntax},
	}
	ints := [?]Int_Opt {
		{"tabstop", "ts", &o.tabstop},
		{"shiftwidth", "sw", &o.shiftwidth},
		{"scrolloff", "so", &o.scrolloff},
	}
	if len(args) == 0 {
		set_message(e, "ts=%d sw=%d %set %snu %srnu %sic %sscs %shls %scul %sai", o.tabstop, o.shiftwidth,
			o.expandtab ? "" : "no", o.number ? "" : "no", o.relativenumber ? "" : "no",
			o.ignorecase ? "" : "no", o.smartcase ? "" : "no", o.hlsearch ? "" : "no",
			o.cursorline ? "" : "no", o.autoindent ? "" : "no")
		return
	}
	rest := args
	outer: for item in strings.fields_iterator(&rest) {
		if eq := strings.index_byte(item, '='); eq >= 0 {
			key, val := item[:eq], item[eq + 1:]
			for opt in ints {
				if key == opt.name || key == opt.short {
					n, ok := strconv.parse_int(val)
					if !ok || n < (key == "scrolloff" || key == "so" ? 0 : 1) {
						set_error(e, "Invalid value: %s", item)
						return
					}
					opt.ptr^ = n
					continue outer
				}
			}
			set_error(e, "Unknown option: %s", key)
			return
		}
		key := item
		query := strings.has_suffix(key, "?")
		toggle := strings.has_suffix(key, "!")
		if query || toggle do key = key[:len(key) - 1]
		value := true
		if strings.has_prefix(key, "no") && !(key == "number" || key == "nu") {
			value = false
			key = key[2:]
		}
		for opt in bools {
			if key == opt.name || key == opt.short {
				switch {
				case query:  set_message(e, "%s%s", opt.ptr^ ? "" : "no", opt.name)
				case toggle: opt.ptr^ = !opt.ptr^
				case:        opt.ptr^ = value
				}
				continue outer
			}
		}
		for opt in ints {
			if key == opt.name || key == opt.short {
				set_message(e, "%s=%d", opt.name, opt.ptr^)
				continue outer
			}
		}
		set_error(e, "Unknown option: %s", item)
		return
	}
	if e.search.pattern != "" do search_compile(e) // ignorecase may have changed
}

// ---------------------------------------------------------------- :theme

load_theme :: proc(e: ^Editor, arg: string) {
	path := len(arg) > 0 ? expand_path(arg) : e.theme_path
	if len(path) == 0 {
		e.theme = theme.default_theme()
		set_message(e, "Using the built-in theme")
		return
	}
	t, msg, ok := theme.load(path)
	if !ok {
		set_error(e, "%s", msg)
		return
	}
	e.theme = t
	if path != e.theme_path {
		delete(e.theme_path)
		e.theme_path = strings.clone(path)
	}
	if msg != "" {
		set_error(e, "theme loaded with a warning: %s", msg)
	} else {
		set_message(e, "theme: %s", path)
	}
}

@(private = "file")
show_registers :: proc(e: ^Editor) {
	sb := strings.builder_make(context.temp_allocator)
	names := "\"0abcdefghijklmnopqrstuvwxyz"
	for name in names {
		r, ok := e.registers[name]
		if !ok do continue
		preview := r.text
		if len(preview) > 20 do preview = preview[:20]
		preview, _ = strings.replace_all(preview, "\n", "^J", context.temp_allocator)
		fmt.sbprintf(&sb, "\"%c %s   ", name, preview)
	}
	if strings.builder_len(sb) == 0 {
		set_message(e, "No registers set")
	} else {
		set_message(e, "%s", strings.to_string(sb))
	}
}
