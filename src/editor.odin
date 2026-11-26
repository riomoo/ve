package ve

import "core:fmt"
import "core:strings"
import "term"
import "theme"

Mode :: enum u8 {
	Normal,
	Insert,
	Visual,
	Visual_Line,
	Command, // ':' '/' '?' - see Editor.cmd_prefix
}

Options :: struct {
	number:         bool,
	relativenumber: bool,
	tabstop:        int,
	shiftwidth:     int,
	expandtab:      bool,
	autoindent:     bool,
	ignorecase:     bool,
	smartcase:      bool,
	hlsearch:       bool,
	syntax:         bool,
	cursorline:     bool,
	scrolloff:      int,
}

DEFAULT_OPTIONS :: Options {
	number     = true,
	tabstop    = 4,
	shiftwidth = 4,
	autoindent = true,
	ignorecase = true,
	smartcase  = true,
	hlsearch   = true,
	syntax     = true,
	cursorline = true,
	scrolloff  = 3,
}

Register :: struct {
	text:     string,
	linewise: bool,
}

Editor :: struct {
	buf:          Buffer,
	cur:          Pos,
	want_vcol:    int, // column j/k aim for; max(int) after `$`
	top, left:    int, // first visible line / screen column
	mode:         Mode,
	opt:          Options,
	theme:        theme.Theme,
	theme_path:   string,
	screen:       term.Screen,
	quit:         bool,
	intro:        bool, // show the start screen (no file given, nothing typed yet)

	// normal mode: keys typed so far for the command being parsed
	pending:      [dynamic]rune,

	// command line (':' '/' '?')
	cmd_prefix:   rune,
	cmdline:      [dynamic]u8,
	cmd_history:  [dynamic]string,
	history_idx:  int,
	cmd_origin:   Pos, // cursor when '/' started, restored on cancel

	message:      string,
	message_err:  bool,

	registers:    map[rune]Register,
	visual_start: Pos,
	mark_lt:      Pos, // '<
	mark_gt:      Pos, // '>

	search:       Search,
	last_find:    [2]rune, // f/t/F/T and its char, for ; and ,

	// dot repeat
	last_change:  [dynamic]rune,
	recording:    [dynamic]rune,
	is_recording: bool,
	replaying:    bool,
	insert_count: int,
	insert_start: int, // index in `recording` where typed text began
	insert_kind:  rune, // command that entered insert (i, a, o, ...)

	syntax:       Syntax_State,
}

// Keys are turned into runes before dispatch so that recorded keys (for `.`)
// replay through exactly the same code path. Special keys use private-use runes.
K_ESC :: rune(0x1b)
K_ENTER :: rune('\r')
K_TAB :: rune('\t')
K_BS :: rune(0x7f)
K_UP :: rune(0xe000)
K_DOWN :: rune(0xe001)
K_LEFT :: rune(0xe002)
K_RIGHT :: rune(0xe003)
K_HOME :: rune(0xe004)
K_END :: rune(0xe005)
K_PGUP :: rune(0xe006)
K_PGDN :: rune(0xe007)
K_DEL :: rune(0xe008)
K_INS :: rune(0xe009)

ctrl :: #force_inline proc(c: rune) -> rune {return c & 0x1f}

key_to_runes :: proc(k: term.Key) -> (out: [2]rune, n: int) {
	switch k.kind {
	case .None:      return {}, 0
	case .Enter:     out[0] = K_ENTER
	case .Tab:       out[0] = K_TAB
	case .Backspace: out[0] = K_BS
	case .Escape:    out[0] = K_ESC
	case .Up:        out[0] = K_UP
	case .Down:      out[0] = K_DOWN
	case .Left:      out[0] = K_LEFT
	case .Right:     out[0] = K_RIGHT
	case .Home:      out[0] = K_HOME
	case .End:       out[0] = K_END
	case .Page_Up:   out[0] = K_PGUP
	case .Page_Down: out[0] = K_PGDN
	case .Delete:    out[0] = K_DEL
	case .Insert:    out[0] = K_INS
	case .Char:
		r := k.ctrl ? ctrl(k.r) : k.r
		if k.alt {
			// Terminals send Alt-x as ESC x; vim treats it the same way.
			return {K_ESC, r}, 2
		}
		out[0] = r
	}
	return out, 1
}

editor_init :: proc(e: ^Editor) {
	buffer_init(&e.buf)
	e.opt = DEFAULT_OPTIONS
	e.theme = theme.default_theme()
	e.registers = make(map[rune]Register)
	e.search.hl_on = true
}

editor_destroy :: proc(e: ^Editor) {
	buffer_destroy(&e.buf)
	for _, r in e.registers do delete(r.text)
	delete(e.registers)
	delete(e.pending)
	delete(e.cmdline)
	for h in e.cmd_history do delete(h)
	delete(e.cmd_history)
	delete(e.message)
	delete(e.last_change)
	delete(e.recording)
	delete(e.theme_path)
	search_destroy(&e.search)
	syntax_destroy(&e.syntax)
}

// set_message shows text on the bottom line until the next key.
set_message :: proc(e: ^Editor, format: string, args: ..any) {
	delete(e.message)
	e.message = fmt.aprintf(format, ..args)
	e.message_err = false
}

set_error :: proc(e: ^Editor, format: string, args: ..any) {
	set_message(e, format, ..args)
	e.message_err = true
}

// ---------------------------------------------------------------- dispatch

handle_key :: proc(e: ^Editor, k: term.Key) {
	runes, n := key_to_runes(k)
	for i in 0 ..< n do handle_rune(e, runes[i])
}

handle_rune :: proc(e: ^Editor, r: rune) {
	if e.mode != .Command && !e.replaying {
		delete(e.message)
		e.message = ""
	}
	// like vim, the intro stays up while typing an ex command
	if e.intro && !(e.mode == .Command || (e.mode == .Normal && r == ':' && len(e.pending) == 0)) {
		e.intro = false
	}
	switch e.mode {
	case .Normal, .Visual, .Visual_Line:
		normal_rune(e, r)
	case .Insert:
		if e.is_recording && !e.replaying do append(&e.recording, r)
		insert_rune(e, r)
	case .Command:
		command_rune(e, r)
	}
}

// replay feeds recorded keys back through the editor (used by `.` and counts).
replay :: proc(e: ^Editor, keys: []rune) {
	was := e.replaying
	e.replaying = true
	for r in keys do handle_rune(e, r)
	e.replaying = was
}

// ---------------------------------------------------------------- cursor

cur_line :: proc(e: ^Editor) -> string {return line_text(&e.buf, e.cur.line)}

// clamp_cursor keeps the cursor on a real character (normal mode rules).
clamp_cursor :: proc(e: ^Editor) {
	e.cur.line = clamp(e.cur.line, 0, line_count(&e.buf) - 1)
	line := cur_line(e)
	past_end := e.mode == .Insert
	limit := past_end ? len(line) : last_col(line)
	e.cur.col = clamp(e.cur.col, 0, limit)
	// never sit inside a multi-byte character
	for e.cur.col > 0 && e.cur.col < len(line) && (line[e.cur.col] & 0xc0) == 0x80 do e.cur.col -= 1
}

// set_cursor moves the cursor and records the column for j/k.
set_cursor :: proc(e: ^Editor, p: Pos) {
	e.cur = p
	clamp_cursor(e)
	update_want(e)
}

update_want :: proc(e: ^Editor) {
	e.want_vcol = vcol_of(cur_line(e), e.cur.col, e.opt.tabstop)
}

text_rows :: proc(e: ^Editor) -> int {return max(e.screen.h - 2, 1)}

// ---------------------------------------------------------------- insert mode

enter_insert :: proc(e: ^Editor, kind: rune, count: int) {
	e.mode = .Insert
	e.insert_count = max(count, 1)
	e.insert_kind = kind
	e.insert_start = len(e.recording)
	clamp_cursor(e)
}

insert_rune :: proc(e: ^Editor, r: rune) {
	b := &e.buf
	switch r {
	case K_ESC, ctrl('c'):
		leave_insert(e)
	case K_ENTER, ctrl('j'), ctrl('m'):
		indent := e.opt.autoindent ? strings.clone(indent_of(cur_line(e)), context.temp_allocator) : ""
		// drop trailing blanks of an auto-indented line that was left empty
		line := cur_line(e)
		if e.opt.autoindent && len(strings.trim_space(line)) == 0 && e.cur.col == len(line) && len(line) > 0 {
			delete_range(b, {e.cur.line, 0}, e.cur)
			e.cur.col = 0
		}
		if e.opt.autoindent {
			// the text moved to the new line loses its leading blanks (vim does this)
			line = cur_line(e)
			blanks := e.cur.col
			for blanks < len(line) && (line[blanks] == ' ' || line[blanks] == '\t') do blanks += 1
			if blanks > e.cur.col do delete_range(b, e.cur, {e.cur.line, blanks})
		}
		e.cur = insert_text(b, e.cur, strings.concatenate({"\n", indent}, context.temp_allocator))
	case K_BS, ctrl('h'):
		if e.cur.col > 0 {
			start := Pos{e.cur.line, prev_col(cur_line(e), e.cur.col)}
			delete_range(b, start, e.cur)
			e.cur = start
		} else if e.cur.line > 0 {
			start := Pos{e.cur.line - 1, line_len(b, e.cur.line - 1)}
			delete_range(b, start, e.cur)
			e.cur = start
		}
	case K_DEL:
		line := cur_line(e)
		if e.cur.col < len(line) {
			delete_range(b, e.cur, {e.cur.line, next_col(line, e.cur.col)})
		} else if e.cur.line + 1 < line_count(b) {
			delete_range(b, e.cur, {e.cur.line + 1, 0})
		}
	case ctrl('w'):
		line := cur_line(e)
		c := e.cur.col
		for c > 0 && char_class(char_at(line, prev_col(line, c)), false) == .Blank do c = prev_col(line, c)
		if c > 0 {
			cls := char_class(char_at(line, prev_col(line, c)), false)
			for c > 0 && char_class(char_at(line, prev_col(line, c)), false) == cls do c = prev_col(line, c)
		}
		if c == e.cur.col && e.cur.line > 0 {
			insert_rune(e, K_BS)
			return
		}
		delete_range(b, {e.cur.line, c}, e.cur)
		e.cur.col = c
	case ctrl('u'):
		start := Pos{e.cur.line, 0}
		if fnb := first_nonblank(cur_line(e)); fnb < e.cur.col do start.col = fnb
		delete_range(b, start, e.cur)
		e.cur = start
	case K_TAB:
		if e.opt.expandtab {
			vc := vcol_of(cur_line(e), e.cur.col, e.opt.tabstop)
			n := e.opt.shiftwidth - vc % e.opt.shiftwidth
			e.cur = insert_text(b, e.cur, strings.repeat(" ", n, context.temp_allocator))
		} else {
			e.cur = insert_text(b, e.cur, "\t")
		}
	case K_LEFT:
		e.cur.col = prev_col(cur_line(e), e.cur.col)
	case K_RIGHT:
		e.cur.col = next_col(cur_line(e), e.cur.col)
	case K_UP, K_DOWN:
		e.cur.line = clamp(e.cur.line + (r == K_UP ? -1 : 1), 0, line_count(b) - 1)
		e.cur.col = col_for_vcol(cur_line(e), e.want_vcol, e.opt.tabstop, true)
		return
	case K_HOME:
		e.cur.col = 0
	case K_END:
		e.cur.col = len(cur_line(e))
	case:
		if r < 0x20 || (r >= 0xe000 && r <= 0xe0ff) do return // unbound control key
		buf, n := encode_rune(r)
		e.cur = insert_text(b, e.cur, string(buf[:n]))
		if r == '}' || r == ')' || r == ']' do dedent_closer(e)
	}
	update_want(e)
}

// dedent_closer: typing a closing bracket on an otherwise blank line lines it
// up with the line that opened the block (like vim's smartindent for '}').
@(private = "file")
dedent_closer :: proc(e: ^Editor) {
	line := cur_line(e)
	if len(strings.trim_space(line)) != 1 || e.cur.line == 0 do return
	prev := line_text(&e.buf, e.cur.line - 1)
	want := indent_of(prev)
	t := strings.trim_space(prev)
	if len(t) > 0 && (t[len(t) - 1] == '{' || t[len(t) - 1] == '(' || t[len(t) - 1] == '[') do return
	have := indent_of(line)
	if len(have) <= len(want) do return
	// remove one level of indentation
	remove := e.opt.expandtab ? min(e.opt.shiftwidth, len(have)) : 1
	if have[len(have) - 1] == '\t' do remove = 1
	delete_range(&e.buf, {e.cur.line, len(have) - remove}, {e.cur.line, len(have)})
	e.cur.col -= remove
}

leave_insert :: proc(e: ^Editor) {
	// count: `3ihi<Esc>` types "hi" three times
	if e.insert_count > 1 && !e.replaying {
		typed := make([dynamic]rune, context.temp_allocator)
		if e.insert_kind == 'o' || e.insert_kind == 'O' do append(&typed, K_ENTER)
		end := len(e.recording)
		if end > 0 && (e.recording[end - 1] == K_ESC || e.recording[end - 1] == ctrl('c')) do end -= 1
		append(&typed, ..e.recording[e.insert_start:end])
		n := e.insert_count
		e.insert_count = 1
		e.replaying = true
		for _ in 1 ..< n do for r in typed do insert_rune(e, r)
		e.replaying = false
	}
	e.mode = .Normal
	e.cur.col = prev_col(cur_line(e), e.cur.col)
	clamp_cursor(e)
	update_want(e)
	finish_recording(e)
	undo_commit(&e.buf)
}

encode_rune :: proc(r: rune) -> ([4]u8, int) {
	buf: [4]u8
	switch {
	case r < 0x80:
		buf[0] = u8(r)
		return buf, 1
	case r < 0x800:
		buf[0] = 0xc0 | u8(r >> 6)
		buf[1] = 0x80 | u8(r & 0x3f)
		return buf, 2
	case r < 0x10000:
		buf[0] = 0xe0 | u8(r >> 12)
		buf[1] = 0x80 | u8((r >> 6) & 0x3f)
		buf[2] = 0x80 | u8(r & 0x3f)
		return buf, 3
	}
	buf[0] = 0xf0 | u8(r >> 18)
	buf[1] = 0x80 | u8((r >> 12) & 0x3f)
	buf[2] = 0x80 | u8((r >> 6) & 0x3f)
	buf[3] = 0x80 | u8(r & 0x3f)
	return buf, 4
}

// ---------------------------------------------------------------- dot repeat

start_recording :: proc(e: ^Editor, keys: []rune) {
	if e.replaying do return
	clear(&e.recording)
	append(&e.recording, ..keys)
	e.is_recording = true
}

finish_recording :: proc(e: ^Editor) {
	if !e.is_recording || e.replaying do return
	clear(&e.last_change)
	append(&e.last_change, ..e.recording[:])
	e.is_recording = false
}

// ---------------------------------------------------------------- registers

set_register :: proc(e: ^Editor, reg: rune, text: string, linewise: bool, is_yank: bool) {
	if reg == '_' do return
	store :: proc(e: ^Editor, name: rune, text: string, linewise: bool) {
		if old, ok := e.registers[name]; ok do delete(old.text)
		e.registers[name] = {strings.clone(text), linewise}
	}
	target := reg
	if target >= 'A' && target <= 'Z' {
		// appending to a named register
		target += 32
		old := e.registers[target]
		joined := strings.concatenate({old.text, text}, context.temp_allocator)
		store(e, target, joined, old.linewise || linewise)
	} else if target != 0 && target != '"' {
		store(e, target, text, linewise)
	}
	store(e, '"', text, linewise)
	if is_yank do store(e, '0', text, linewise)
	if reg == '+' || reg == '*' do osc52_copy(text)
}

get_register :: proc(e: ^Editor, reg: rune) -> (Register, bool) {
	name := reg == 0 ? '"' : reg
	if name >= 'A' && name <= 'Z' do name += 32
	if name == '+' || name == '*' do name = '"' // terminals can't be read back portably
	r, ok := e.registers[name]
	return r, ok
}

// osc52_copy puts text on the system clipboard through the terminal
// (supported by most modern terminals, and by tmux with set-clipboard on).
osc52_copy :: proc(text: string) {
	ALPHABET := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, "\x1b]52;c;")
	data := transmute([]u8)text
	for i := 0; i < len(data); i += 3 {
		n := min(3, len(data) - i)
		v := u32(data[i]) << 16
		if n > 1 do v |= u32(data[i + 1]) << 8
		if n > 2 do v |= u32(data[i + 2])
		strings.write_byte(&sb, ALPHABET[(v >> 18) & 63])
		strings.write_byte(&sb, ALPHABET[(v >> 12) & 63])
		strings.write_byte(&sb, n > 1 ? ALPHABET[(v >> 6) & 63] : '=')
		strings.write_byte(&sb, n > 2 ? ALPHABET[v & 63] : '=')
	}
	strings.write_string(&sb, "\x07")
	term.write_string(strings.to_string(sb))
}
