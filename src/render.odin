package ve

import "core:fmt"
import "core:strings"
import "term"
import "theme"

col :: proc(e: ^Editor, r: theme.Role) -> term.Color {
	c := e.theme.colors[r]
	return c == theme.NONE ? term.DEFAULT : term.Color(c)
}

hl_role :: proc(h: Hl) -> theme.Role {
	switch h {
	case .Normal:   return .Foreground
	case .Comment:  return .Comment
	case .Keyword:  return .Keyword
	case .Type:     return .Type
	case .String:   return .String
	case .Number:   return .Number
	case .Constant: return .Constant
	case .Function: return .Function
	case .Operator: return .Operator
	}
	return .Foreground
}

gutter_width :: proc(e: ^Editor) -> int {
	if !e.opt.number && !e.opt.relativenumber do return 0
	digits := len(fmt.tprint(line_count(&e.buf)))
	return max(digits, 3) + 1
}

// scroll_to_cursor adjusts top/left so the cursor stays visible.
scroll_to_cursor :: proc(e: ^Editor) {
	rows := text_rows(e)
	so := min(e.opt.scrolloff, (rows - 1) / 2)
	if e.cur.line < e.top + so do e.top = e.cur.line - so
	if e.cur.line >= e.top + rows - so do e.top = e.cur.line - rows + so + 1
	e.top = clamp(e.top, 0, max(line_count(&e.buf) - 1, 0))

	tw := max(e.screen.w - gutter_width(e), 1)
	line := cur_line(e)
	v := vcol_of(line, e.cur.col, e.opt.tabstop)
	w := e.cur.col < len(line) ? display_width(char_at(line, e.cur.col), v, e.opt.tabstop) : 1
	if v < e.left do e.left = v
	if v + w > e.left + tw do e.left = v + w - tw
	e.left = max(e.left, 0)
}

render :: proc(e: ^Editor) {
	s := &e.screen
	term.screen_sync_size(s)
	scroll_to_cursor(e)
	b := &e.buf

	bg, fg := col(e, .Background), col(e, .Foreground)
	term.screen_clear(s, fg, bg)

	rows := text_rows(e)
	gw := gutter_width(e)
	ts := e.opt.tabstop
	visual := e.mode == .Visual || e.mode == .Visual_Line
	vs, ve: Pos
	if visual do vs, ve, _ = visual_range(e)

	show_search := e.opt.hlsearch && e.search.hl_on && len(e.search.pattern) > 0
	matches := make([dynamic][2]int, context.temp_allocator)
	if e.opt.syntax do syntax_prepare(e)
	lang := e.opt.syntax ? e.syntax.lang : nil
	hl := make([dynamic]Hl, context.temp_allocator)

	for row in 0 ..< rows {
		li := e.top + row
		if li >= line_count(b) {
			term.screen_put(s, 0, row, '~', col(e, .Border), bg)
			continue
		}
		line := line_text(b, li)
		is_cur := li == e.cur.line
		row_bg := bg
		if e.opt.cursorline && is_cur && !visual do row_bg = col(e, .Current_Line)
		term.screen_fill(s, gw, row, s.w, fg, row_bg)

		// line numbers
		if gw > 0 {
			n := li + 1
			if e.opt.relativenumber && !is_cur do n = abs(li - e.cur.line)
			label := fmt.tprint(n)
			nfg := is_cur ? col(e, .Line_Number_Current) : col(e, .Line_Number)
			x := gw - 1 - len(label)
			if e.opt.relativenumber && e.opt.number && is_cur do x = 0
			term.screen_print(s, max(x, 0), row, label, nfg, bg)
		}

		resize(&hl, len(line))
		if lang != nil {
			in_block := li < len(e.syntax.in_block) ? e.syntax.in_block[li] : false
			highlight_line(lang, line, in_block, hl[:])
		} else {
			for &h in hl do h = .Normal
		}
		if show_search do line_matches(e, line, &matches)

		m := 0
		vcol := 0
		for r, i in line {
			w := display_width(r, vcol, ts)
			x := gw + vcol - e.left
			vcol += w
			if x < gw do continue
			if x >= s.w do break

			cfg := col(e, hl_role(hl[i]))
			cbg := row_bg
			if show_search {
				for m < len(matches) && matches[m][1] <= i do m += 1
				if m < len(matches) && matches[m][0] <= i && i < matches[m][1] {
					cbg = col(e, .Search)
					cfg = col(e, .Background)
				}
			}
			if visual && in_range({li, i}, vs, ve) do cbg = col(e, .Selection)

			switch {
			case r == '\t':
				for k in 0 ..< w do term.screen_put(s, x + k, row, ' ', cfg, cbg)
			case r < 0x20 || r == 0x7f:
				ctl := r == 0x7f ? '?' : r + 64
				term.screen_put(s, x, row, '^', col(e, .Operator), cbg)
				term.screen_put(s, x + 1, row, ctl, col(e, .Operator), cbg)
			case:
				term.screen_put(s, x, row, r, cfg, cbg)
			}
		}
		// show selected line ends (and empty lines) like vim does
		if visual && in_range({li, len(line)}, vs, ve) && li < ve.line {
			x := gw + vcol - e.left
			if x >= gw && x < s.w do term.screen_put(s, x, row, ' ', fg, col(e, .Selection))
		}
	}

	if e.intro do draw_intro(e, rows)
	draw_status(e, rows)
	draw_cmdline(e, rows + 1)

	// cursor
	if e.mode == .Command {
		s.cursor_x = min(1 + strings.rune_count(string(e.cmdline[:])), s.w - 1)
		s.cursor_y = s.h - 1
		s.cursor_shape = .Bar
	} else {
		v := vcol_of(cur_line(e), e.cur.col, ts)
		s.cursor_x = clamp(gw + v - e.left, 0, s.w - 1)
		s.cursor_y = clamp(e.cur.line - e.top, 0, rows - 1)
		s.cursor_shape = e.mode == .Insert ? .Bar : .Block
	}
	s.cursor_visible = true
	term.screen_present(s)
}

@(private = "file")
in_range :: proc(p, start, end: Pos) -> bool {
	return !pos_less(p, start) && pos_less(p, end)
}

@(private = "file")
draw_status :: proc(e: ^Editor, y: int) {
	s := &e.screen
	b := &e.buf
	panel, text := col(e, .Panel), col(e, .Panel_Text)
	term.screen_fill(s, 0, y, s.w, text, panel)

	label: string
	mode_bg: theme.Role
	switch e.mode {
	case .Normal:      label, mode_bg = " NORMAL ", .Mode_Normal
	case .Insert:      label, mode_bg = " INSERT ", .Mode_Insert
	case .Visual:      label, mode_bg = " VISUAL ", .Mode_Visual
	case .Visual_Line: label, mode_bg = " V-LINE ", .Mode_Visual
	case .Command:     label, mode_bg = " COMMAND ", .Mode_Command
	}
	x := term.screen_print(s, 0, y, label, col(e, .Mode_Text), col(e, mode_bg), {.Bold})

	name := len(b.path) > 0 ? b.path : "[No Name]"
	x = term.screen_print(s, x + 1, y, name, text, panel)
	if modified(b) do x = term.screen_print(s, x, y, " [+]", col(e, .Warning), panel, {.Bold})

	// right side: language, position, percentage
	pct: string
	rows := text_rows(e)
	switch {
	case line_count(b) <= rows:          pct = "All"
	case e.top == 0:                     pct = "Top"
	case e.top + rows >= line_count(b):  pct = "Bot"
	case:                                pct = fmt.tprintf("%d%%", e.cur.line * 100 / max(line_count(b) - 1, 1))
	}
	lang := e.syntax.lang != nil ? e.syntax.lang.name : ""
	v := vcol_of(cur_line(e), e.cur.col, e.opt.tabstop)
	right := fmt.tprintf("%s  %d:%d  %s ", lang, e.cur.line + 1, v + 1, pct)
	rx := s.w - strings.rune_count(right)
	if rx > x + 1 do term.screen_print(s, rx, y, right, text, panel)
}

@(private = "file")
draw_cmdline :: proc(e: ^Editor, y: int) {
	s := &e.screen
	bg := col(e, .Background)
	term.screen_fill(s, 0, y, s.w, col(e, .Foreground), bg)
	if e.mode == .Command {
		x := term.screen_put(s, 0, y, e.cmd_prefix, col(e, .Foreground), bg)
		// keep the end of a long command visible
		text := string(e.cmdline[:])
		over := strings.rune_count(text) - (s.w - 2)
		for over > 0 && len(text) > 0 {
			text = text[next_col(text, 0):]
			over -= 1
		}
		term.screen_print(s, x, y, text, col(e, .Foreground), bg)
		return
	}
	if len(e.message) > 0 {
		term.screen_print(s, 0, y, e.message, col(e, e.message_err ? .Error : .Message), bg, e.message_err ? {.Bold} : {})
	}
	// showcmd: the keys of a command still being typed
	if len(e.pending) > 0 {
		sb := strings.builder_make(context.temp_allocator)
		for r in e.pending {
			if r < 0x20 {
				strings.write_byte(&sb, '^')
				strings.write_rune(&sb, r + 64)
			} else if r < 0xe000 {
				strings.write_rune(&sb, r)
			}
		}
		pk := strings.to_string(sb)
		term.screen_print(s, max(s.w - 12, 0), y, pk, col(e, .Foreground), bg)
	}
}

// ---------------------------------------------------------------- intro

// The logo as cell art: a moss `v` and a brass block cursor with the `e`
// cut out of it. Each pixel is two cells wide so it looks square.
@(rodata)
INTRO_ART := [9]string {
	"XX.....XX.BBBBBBBBB",
	"XX.....XX.BB#####BB",
	"XX.....XX.B##BBB##B",
	".XX...XX..B##BBB##B",
	".XX...XX..B#######B",
	"..XX.XX...B##BBBBBB",
	"..XX.XX...B##BBBBBB",
	"...XXX....BB######B",
	"....X.....BBBBBBBBB",
}

@(private = "file")
draw_intro :: proc(e: ^Editor, rows: int) {
	s := &e.screen
	bg := col(e, .Background)
	lines := [?]string {
		"ve " + VERSION,
		"a vim-style editor written in Odin",
		"",
		"type  :q<Enter>            to exit         ",
		"type  :help<Enter>         for commands    ",
		"type  :theme file<Enter>   to load a theme ",
	}
	art_h := len(INTRO_ART) + 2
	show_art := rows >= art_h + len(lines) + 2 && s.w >= 2 * len(INTRO_ART[0]) + 2
	total := len(lines) + (show_art ? art_h : 0)
	if rows < total || s.w < 46 do return

	y := (rows - total) / 2
	if show_art {
		x0 := (s.w - 2 * len(INTRO_ART[0])) / 2
		for row, dy in INTRO_ART {
			for i in 0 ..< len(row) {
				c: term.Color
				switch row[i] {
				case 'X': c = col(e, .Mode_Insert)
				case 'B': c = col(e, .Search)
				case '#': c = bg
				case:     continue
				}
				term.screen_put(s, x0 + 2 * i, y + dy, ' ', c, c)
				term.screen_put(s, x0 + 2 * i + 1, y + dy, ' ', c, c)
			}
		}
		y += art_h
	}
	for line, i in lines {
		x := (s.w - len(line)) / 2
		fg := col(e, i == 0 ? .Foreground : .Comment)
		if i >= 3 do fg = col(e, .Foreground)
		style: term.Style = i == 0 ? {.Bold} : {}
		x = term.screen_print(s, x, y + i, line, fg, bg, style)
	}
}
