package term

import "core:strings"

// Color is 0xRRGGBB, or DEFAULT for the terminal's own color.
Color :: distinct u32
DEFAULT :: Color(0xff000000)

rgb :: proc(r, g, b: u8) -> Color {
	return Color(u32(r) << 16 | u32(g) << 8 | u32(b))
}

Style_Bit :: enum u8 {
	Bold,
	Italic,
	Underline,
	Reverse,
}
Style :: bit_set[Style_Bit; u8]

// A cell with r == 0 is the right half of a double-width rune.
Cell :: struct {
	r:     rune,
	fg:    Color,
	bg:    Color,
	style: Style,
}

Cursor_Shape :: enum u8 {
	Block,
	Bar,
	Underline,
}

Screen :: struct {
	w, h:           int,
	front:          []Cell, // what the terminal currently shows
	back:           []Cell, // what the next present() will show
	out:            strings.Builder,
	cursor_x:       int,
	cursor_y:       int,
	cursor_visible: bool,
	cursor_shape:   Cursor_Shape,
	full_redraw:    bool,
}

screen_init :: proc(s: ^Screen) {
	s.out = strings.builder_make(0, 1 << 16)
	w, h := size()
	screen_resize(s, w, h)
}

screen_destroy :: proc(s: ^Screen) {
	delete(s.front)
	delete(s.back)
	strings.builder_destroy(&s.out)
}

screen_resize :: proc(s: ^Screen, w, h: int) {
	delete(s.front)
	delete(s.back)
	s.w, s.h = max(w, 1), max(h, 1)
	s.front = make([]Cell, s.w * s.h)
	s.back = make([]Cell, s.w * s.h)
	s.full_redraw = true
}

// sync checks the terminal size and resizes if it changed. Returns true on change.
screen_sync_size :: proc(s: ^Screen) -> bool {
	w, h := size()
	if w != s.w || h != s.h {
		screen_resize(s, w, h)
		return true
	}
	return false
}

screen_clear :: proc(s: ^Screen, fg, bg: Color) {
	for &c in s.back do c = {' ', fg, bg, {}}
}

screen_fill :: proc(s: ^Screen, x0, y, x1: int, fg, bg: Color) {
	if y < 0 || y >= s.h do return
	for x in max(x0, 0) ..< min(x1, s.w) {
		s.back[y * s.w + x] = {' ', fg, bg, {}}
	}
}

// screen_put writes one rune and returns how many columns it used.
screen_put :: proc(s: ^Screen, x, y: int, r: rune, fg, bg: Color, style: Style = {}) -> int {
	if y < 0 || y >= s.h || x < 0 || x >= s.w do return 0
	w := rune_width(r)
	i := y * s.w + x
	if w == 2 {
		if x + 1 >= s.w {
			s.back[i] = {' ', fg, bg, style}
			return 1
		}
		s.back[i] = {r, fg, bg, style}
		s.back[i + 1] = {0, fg, bg, style}
		return 2
	}
	s.back[i] = {r, fg, bg, style}
	return 1
}

// screen_print writes a string starting at x and returns the column after it.
screen_print :: proc(s: ^Screen, x, y: int, str: string, fg, bg: Color, style: Style = {}, limit := max(int)) -> int {
	cx := x
	for r in str {
		if cx >= s.w || cx - x >= limit do break
		cx += screen_put(s, cx, y, r, fg, bg, style)
	}
	return cx
}

// screen_present diffs back against front and emits one write.
screen_present :: proc(s: ^Screen) {
	b := &s.out
	strings.builder_reset(b)
	strings.write_string(b, "\x1b[?25l")
	if s.full_redraw do strings.write_string(b, "\x1b[0m\x1b[2J")

	pen_x, pen_y := -1, -1
	last := Cell{fg = Color(0xfeedface), bg = Color(0xfeedface)} // forces first SGR

	for y in 0 ..< s.h {
		for x := 0; x < s.w; x += 1 {
			i := y * s.w + x
			c := s.back[i]
			if !s.full_redraw && c == s.front[i] do continue

			// A changed right half means its left half must be re-emitted.
			if c.r == 0 {
				if x == 0 do continue
				x -= 1
				i -= 1
				c = s.back[i]
				if c.r == 0 do continue
			}

			if pen_x != x || pen_y != y {
				write_cup(b, x, y)
			}
			if c.fg != last.fg || c.bg != last.bg || c.style != last.style {
				write_sgr(b, c)
				last = c
			}
			strings.write_rune(b, c.r)
			pen_x, pen_y = x + 1, y
			if rune_width(c.r) == 2 && x + 1 < s.w {
				x += 1
				pen_x += 1
			}
		}
	}

	strings.write_string(b, "\x1b[0m")
	switch s.cursor_shape {
	case .Block:     strings.write_string(b, "\x1b[2 q")
	case .Bar:       strings.write_string(b, "\x1b[6 q")
	case .Underline: strings.write_string(b, "\x1b[4 q")
	}
	write_cup(b, s.cursor_x, s.cursor_y)
	if s.cursor_visible do strings.write_string(b, "\x1b[?25h")

	write_string(strings.to_string(s.out))
	copy(s.front, s.back)
	s.full_redraw = false
}

@(private)
write_cup :: proc(b: ^strings.Builder, x, y: int) {
	strings.write_string(b, "\x1b[")
	strings.write_int(b, y + 1)
	strings.write_byte(b, ';')
	strings.write_int(b, x + 1)
	strings.write_byte(b, 'H')
}

@(private)
write_sgr :: proc(b: ^strings.Builder, c: Cell) {
	strings.write_string(b, "\x1b[0")
	if .Bold in c.style do strings.write_string(b, ";1")
	if .Italic in c.style do strings.write_string(b, ";3")
	if .Underline in c.style do strings.write_string(b, ";4")
	if .Reverse in c.style do strings.write_string(b, ";7")
	write_color(b, c.fg, "38")
	write_color(b, c.bg, "48")
	strings.write_byte(b, 'm')
}

@(private)
write_color :: proc(b: ^strings.Builder, col: Color, base: string) {
	if col == DEFAULT do return
	strings.write_byte(b, ';')
	strings.write_string(b, base)
	strings.write_string(b, ";2;")
	strings.write_int(b, int((col >> 16) & 0xff))
	strings.write_byte(b, ';')
	strings.write_int(b, int((col >> 8) & 0xff))
	strings.write_byte(b, ';')
	strings.write_int(b, int(col & 0xff))
}

// rune_width: 2 for East Asian wide/fullwidth runes and most emoji, else 1.
rune_width :: proc(r: rune) -> int {
	if r < 0x1100 do return 1
	switch r {
	case 0x1100 ..= 0x115f,
	     0x2e80 ..= 0x303e,
	     0x3041 ..= 0x33ff,
	     0x3400 ..= 0x4dbf,
	     0x4e00 ..= 0x9fff,
	     0xa000 ..= 0xa4cf,
	     0xac00 ..= 0xd7a3,
	     0xf900 ..= 0xfaff,
	     0xfe30 ..= 0xfe4f,
	     0xff00 ..= 0xff60,
	     0xffe0 ..= 0xffe6,
	     0x1f300 ..= 0x1f64f,
	     0x1f900 ..= 0x1f9ff,
	     0x20000 ..= 0x3fffd:
		return 2
	}
	return 1
}
