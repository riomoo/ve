package ve

import "core:fmt"
import "core:strings"

// A normal-mode command, parsed from keys like  "a3d2w  or  ci(  or  5j.
Cmd :: struct {
	reg:    rune, // "x register, 0 = unnamed
	count:  int, // 0 = no count typed
	op:     rune, // d c y < > (0 = none)
	motion: rune, // motion key, or 'i'/'a' for a text object
	marg:   rune, // argument for f/t/F/T/g, or the text object kind
	action: rune, // any other command (x p u i o ...)
	aarg:   rune, // argument for r, Z, z
}

Parse :: enum u8 {
	Done,
	More, // need more keys
	Bad,
}

OPERATORS :: "dcy<>"

@(private = "file")
read_count :: proc(keys: []rune, i: int) -> (count: int, next: int) {
	next = i
	for next < len(keys) {
		r := keys[next]
		if r >= '1' && r <= '9' || (r == '0' && next > i) {
			count = count * 10 + int(r - '0')
			next += 1
		} else {
			break
		}
	}
	return
}

parse_cmd :: proc(keys: []rune, visual: bool) -> (cmd: Cmd, status: Parse) {
	i := 0
	if len(keys) > 0 && keys[0] == '"' {
		if len(keys) < 2 do return cmd, .More
		cmd.reg = keys[1]
		i = 2
	}
	count1: int
	count1, i = read_count(keys, i)
	cmd.count = count1
	if i >= len(keys) do return cmd, .More
	c := keys[i]
	i += 1

	need :: proc(keys: []rune, i: int) -> (rune, bool) {
		if i < len(keys) do return keys[i], true
		return 0, false
	}

	if c == K_ESC do return cmd, .Bad

	if visual {
		switch c {
		case 'i', 'a':
			obj, ok := need(keys, i)
			if !ok do return cmd, .More
			cmd.motion, cmd.marg = c, obj
			return cmd, .Done
		case 'r':
			arg, ok := need(keys, i)
			if !ok do return cmd, .More
			cmd.action, cmd.aarg = c, arg
			return cmd, .Done
		case 'd', 'x', 'X', 'D', 'c', 's', 'C', 'S', 'R', 'y', 'Y', '>', '<', '~', 'u', 'U',
		     'J', 'p', 'P', 'o', 'O', 'v', 'V', ':', K_DEL, ctrl('c'):
			cmd.action = c
			return cmd, .Done
		}
	}

	if !visual && strings.index_rune(OPERATORS, c) >= 0 {
		cmd.op = c
		count2: int
		count2, i = read_count(keys, i)
		if count2 > 0 do cmd.count = max(count1, 1) * count2
		m, ok := need(keys, i)
		if !ok do return cmd, .More
		i += 1
		switch {
		case m == c:
			cmd.motion = '_'
		case m == 'i' || m == 'a':
			obj, has := need(keys, i)
			if !has do return cmd, .More
			cmd.motion, cmd.marg = m, obj
		case motion_needs_arg(m):
			arg, has := need(keys, i)
			if !has do return cmd, .More
			cmd.motion, cmd.marg = m, arg
		case is_motion_key(m):
			cmd.motion = m
		case:
			return cmd, .Bad
		}
		return cmd, .Done
	}

	if motion_needs_arg(c) {
		arg, ok := need(keys, i)
		if !ok do return cmd, .More
		cmd.motion, cmd.marg = c, arg
		return cmd, .Done
	}
	if is_motion_key(c) {
		cmd.motion = c
		return cmd, .Done
	}

	switch c {
	case 'r', 'Z', 'z':
		arg, ok := need(keys, i)
		if !ok do return cmd, .More
		cmd.action, cmd.aarg = c, arg
		return cmd, .Done
	case 'x', 'X', 'D', 'C', 's', 'S', 'Y', 'p', 'P', 'u', '.', 'i', 'a', 'I', 'A', 'o', 'O',
	     'J', '~', 'v', 'V', ':', '/', '?', K_DEL, K_INS, K_PGUP, K_PGDN,
	     ctrl('r'), ctrl('d'), ctrl('u'), ctrl('f'), ctrl('b'), ctrl('e'), ctrl('y'),
	     ctrl('g'), ctrl('l'), ctrl('c'):
		cmd.action = c
		return cmd, .Done
	}
	return cmd, .Bad
}

// is_change: commands that `.` repeats.
@(private = "file")
is_change :: proc(cmd: Cmd) -> bool {
	if cmd.op != 0 do return cmd.op != 'y'
	switch cmd.action {
	case 'x', 'X', 'D', 'C', 's', 'S', 'p', 'P', 'J', 'r', '~', 'i', 'a', 'I', 'A', 'o', 'O', K_DEL, K_INS:
		return true
	}
	return false
}

normal_rune :: proc(e: ^Editor, r: rune) {
	visual := e.mode == .Visual || e.mode == .Visual_Line
	if r == K_ESC || (r == ctrl('c') && len(e.pending) > 0) {
		clear(&e.pending)
		if visual do leave_visual(e)
		return
	}
	append(&e.pending, r)
	cmd, status := parse_cmd(e.pending[:], visual)
	switch status {
	case .More:
		return
	case .Bad:
		clear(&e.pending)
		return
	case .Done:
	}
	keys := make([]rune, len(e.pending), context.temp_allocator)
	copy(keys, e.pending[:])
	clear(&e.pending)

	if visual {
		visual_cmd(e, cmd)
	} else {
		if is_change(cmd) do start_recording(e, keys)
		normal_cmd(e, cmd)
		if e.mode == .Normal do finish_recording(e)
	}
	if e.mode == .Normal do undo_commit(&e.buf)
}

normal_cmd :: proc(e: ^Editor, cmd_in: Cmd) {
	cmd := desugar(cmd_in)
	b := &e.buf
	b.cursor_hint = e.cur
	n := max(cmd.count, 1)

	if cmd.op != 0 {
		start, end: Pos
		linewise := false
		if cmd.motion == 'i' || cmd.motion == 'a' {
			ok: bool
			start, end, linewise, ok = text_object(e, cmd.marg, cmd.motion == 'i', cmd.count)
			if !ok do return
		} else {
			motion := cmd.motion
			// `cw` on a word behaves like `ce` (vim's special case)
			if cmd.op == 'c' && (motion == 'w' || motion == 'W') && char_class(char_at(cur_line(e), e.cur.col), false) != .Blank {
				big := motion == 'W'
				line := cur_line(e)
				cls := char_class(char_at(line, e.cur.col), big)
				t := e.cur.col
				for t < len(line) && char_class(char_at(line, t), big) == cls do t = next_col(line, t)
				end = {e.cur.line, t}
				if n > 1 {
					saved := e.cur
					e.cur = {saved.line, prev_col(line, t)}
					target, _, ok := do_motion(e, big ? 'E' : 'e', 0, n - 1, true)
					e.cur = saved
					if ok do end = {target.line, next_col(line_text(b, target.line), target.col)}
				}
				operate(e, 'c', e.cur, end, false, cmd.reg, n)
				return
			}
			target, kind, ok := do_motion(e, motion, cmd.marg, cmd.count, true)
			if !ok do return
			start, end = pos_order(e.cur, target)
			switch kind {
			case .Linewise:
				linewise = true
			case .Inclusive:
				end.col = next_col(line_text(b, end.line), end.col)
			case .Exclusive:
				// vim's :help exclusive-linewise - an exclusive motion that ends
				// in column 0 stops at the previous line end, and becomes linewise
				// when it started at or before the first non-blank
				if end.col == 0 && end.line > start.line {
					before := line_text(b, start.line)[:start.col]
					if strings.trim_space(before) == "" {
						linewise = true
						end = {end.line - 1, 0}
					} else {
						end = {end.line - 1, line_len(b, end.line - 1)}
					}
				}
			}
		}
		operate(e, cmd.op, start, end, linewise, cmd.reg, n)
		return
	}

	if cmd.motion != 0 {
		target, kind, ok := do_motion(e, cmd.motion, cmd.marg, cmd.count, false)
		if !ok do return
		e.cur = target
		clamp_cursor(e)
		switch cmd.motion {
		case 'j', 'k', K_UP, K_DOWN, ctrl('n'), ctrl('p'):
		case '$', K_END:
			e.want_vcol = max(int)
		case:
			update_want(e)
		}
		_ = kind
		return
	}

	switch cmd.action {
	case 'p', 'P':
		put(e, cmd.reg, cmd.action == 'p', n)
	case 'u':
		for _ in 0 ..< n {
			c, ok := undo(b)
			if !ok {
				set_message(e, "Already at oldest change")
				break
			}
			set_cursor(e, c)
		}
	case ctrl('r'):
		for _ in 0 ..< n {
			c, ok := redo(b)
			if !ok {
				set_message(e, "Already at newest change")
				break
			}
			set_cursor(e, c)
		}
	case '.':
		repeat_last(e, cmd.count)
	case 'i', K_INS:
		enter_insert(e, 'i', n)
	case 'a':
		if len(cur_line(e)) > 0 do e.cur.col = next_col(cur_line(e), e.cur.col)
		enter_insert(e, 'a', n)
	case 'I':
		e.cur.col = first_nonblank(cur_line(e))
		if strings.trim_space(cur_line(e)) == "" do e.cur.col = len(cur_line(e))
		enter_insert(e, 'I', n)
	case 'A':
		e.cur.col = len(cur_line(e))
		enter_insert(e, 'A', n)
	case 'o':
		indent := e.opt.autoindent ? indent_of(cur_line(e)) : ""
		e.cur = insert_text(b, {e.cur.line, line_len(b, e.cur.line)}, strings.concatenate({"\n", indent}, context.temp_allocator))
		enter_insert(e, 'o', n)
	case 'O':
		indent := e.opt.autoindent ? strings.clone(indent_of(cur_line(e)), context.temp_allocator) : ""
		insert_text(b, {e.cur.line, 0}, strings.concatenate({indent, "\n"}, context.temp_allocator))
		e.cur = {e.cur.line, len(indent)}
		enter_insert(e, 'O', n)
	case 'J':
		join_lines(e, e.cur.line, max(n, 2))
	case 'r':
		replace_chars(e, cmd.aarg, n)
	case '~':
		line := cur_line(e)
		if len(line) == 0 do return
		end := e.cur.col
		for _ in 0 ..< n do end = next_col(line, end)
		change_case(e, e.cur, {e.cur.line, end}, '~')
		e.cur.col = end
		clamp_cursor(e)
		update_want(e)
	case 'v', 'V':
		e.mode = cmd.action == 'v' ? .Visual : .Visual_Line
		e.visual_start = e.cur
	case ':', '/', '?':
		start_cmdline(e, cmd.action, cmd.count > 0 ? fmt.tprintf(".,.+%d", cmd.count - 1) : "")
	case 'Z':
		switch cmd.aarg {
		case 'Z': ex_run(e, "x")
		case 'Q': ex_run(e, "q!")
		}
	case 'z':
		rows := text_rows(e)
		switch cmd.aarg {
		case 'z', '.': e.top = max(e.cur.line - rows / 2, 0)
		case 't', K_ENTER: e.top = e.cur.line
		case 'b', '-': e.top = max(e.cur.line - rows + 1, 0)
		}
	case ctrl('d'), ctrl('u'), ctrl('f'), ctrl('b'), K_PGDN, K_PGUP:
		rows := text_rows(e)
		amount: int
		switch cmd.action {
		case ctrl('d'): amount = rows / 2
		case ctrl('u'): amount = -rows / 2
		case ctrl('f'), K_PGDN: amount = max(rows - 2, 1)
		case: amount = -max(rows - 2, 1)
		}
		last := line_count(b) - 1
		e.top = clamp(e.top + amount, 0, max(last - rows / 2, 0))
		e.cur.line = clamp(e.cur.line + amount, 0, last)
		e.cur.col = first_nonblank(cur_line(e))
		update_want(e)
	case ctrl('e'), ctrl('y'):
		dir := cmd.action == ctrl('e') ? n : -n
		e.top = clamp(e.top + dir, 0, line_count(b) - 1)
		rows := text_rows(e)
		if e.cur.line < e.top do e.cur.line = e.top
		if e.cur.line >= e.top + rows do e.cur.line = e.top + rows - 1
		e.cur.col = col_for_vcol(cur_line(e), e.want_vcol, e.opt.tabstop, false)
	case ctrl('g'):
		show_file_info(e)
	case ctrl('l'):
		e.screen.full_redraw = true
	case ctrl('c'):
		set_message(e, "Type  :q  and press Enter to exit ve")
	}
}

// desugar rewrites shorthand commands as operator + motion.
@(private = "file")
desugar :: proc(c: Cmd) -> Cmd {
	out := c
	switch c.action {
	case 'x', K_DEL: out.op, out.motion = 'd', 'l'
	case 'X':        out.op, out.motion = 'd', 'h'
	case 'D':        out.op, out.motion = 'd', '$'
	case 'C':        out.op, out.motion = 'c', '$'
	case 's':        out.op, out.motion = 'c', 'l'
	case 'S':        out.op, out.motion = 'c', '_'
	case 'Y':        out.op, out.motion = 'y', '_'
	case:            return c
	}
	out.action = 0
	return out
}

// ---------------------------------------------------------------- operators

// operate applies d/c/y/</>/case operators. For linewise, start.line and
// end.line are the first and last line affected.
operate :: proc(e: ^Editor, op: rune, start, end: Pos, linewise: bool, reg: rune, count: int) {
	b := &e.buf
	switch op {
	case 'y':
		text := linewise ? lines_text(b, start.line, end.line) : buffer_text(b, start, end, context.temp_allocator)
		set_register(e, reg, text, linewise, true)
		if linewise {
			e.cur.line = start.line
		} else {
			e.cur = start
		}
		clamp_cursor(e)
		update_want(e)
	case 'd':
		if linewise {
			set_register(e, reg, lines_text(b, start.line, end.line), true, false)
			delete_lines(e, start.line, end.line)
			e.cur.line = min(start.line, line_count(b) - 1)
			e.cur.col = first_nonblank(cur_line(e))
		} else {
			text := delete_range(b, start, end)
			set_register(e, reg, text, false, false)
			e.cur = start
		}
		clamp_cursor(e)
		update_want(e)
	case 'c':
		if linewise {
			set_register(e, reg, lines_text(b, start.line, end.line), true, false)
			indent := e.opt.autoindent ? strings.clone(indent_of(line_text(b, start.line)), context.temp_allocator) : ""
			delete_range(b, {start.line, 0}, {end.line, line_len(b, end.line)})
			e.cur = insert_text(b, {start.line, 0}, indent)
		} else {
			text := delete_range(b, start, end)
			set_register(e, reg, text, false, false)
			e.cur = start
		}
		enter_insert(e, 'c', 1)
	case '>', '<':
		for li in start.line ..= end.line do shift_line(e, li, op == '>', count)
		e.cur = {start.line, first_nonblank(line_text(b, start.line))}
		update_want(e)
	case '~', 'u', 'U':
		if linewise {
			change_case(e, {start.line, 0}, {end.line, line_len(b, end.line)}, op)
		} else {
			change_case(e, start, end, op)
		}
		e.cur = linewise ? Pos{start.line, e.cur.col} : start
		clamp_cursor(e)
	}
}

lines_text :: proc(b: ^Buffer, first, last: int) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for li in first ..= last {
		strings.write_string(&sb, line_text(b, li))
		strings.write_byte(&sb, '\n')
	}
	return strings.to_string(sb)
}

delete_lines :: proc(e: ^Editor, first, last: int) {
	b := &e.buf
	switch {
	case last + 1 < line_count(b):
		delete_range(b, {first, 0}, {last + 1, 0})
	case first > 0:
		delete_range(b, {first - 1, line_len(b, first - 1)}, {last, line_len(b, last)})
	case:
		delete_range(b, {0, 0}, {last, line_len(b, last)})
	}
}

shift_line :: proc(e: ^Editor, li: int, right: bool, times: int) {
	b := &e.buf
	line := line_text(b, li)
	if len(line) == 0 do return
	ind := indent_of(line)
	width := vcol_of(line, len(ind), e.opt.tabstop)
	sw := e.opt.shiftwidth
	if right {
		width = (width / sw + times) * sw
	} else {
		width = max(((width + sw - 1) / sw - times) * sw, 0)
	}
	new_ind: string
	if e.opt.expandtab {
		new_ind = strings.repeat(" ", width, context.temp_allocator)
	} else {
		new_ind = strings.concatenate({strings.repeat("\t", width / e.opt.tabstop, context.temp_allocator), strings.repeat(" ", width % e.opt.tabstop, context.temp_allocator)}, context.temp_allocator)
	}
	if new_ind == ind do return
	delete_range(b, {li, 0}, {li, len(ind)})
	insert_text(b, {li, 0}, new_ind)
}

change_case :: proc(e: ^Editor, start, end: Pos, op: rune) {
	b := &e.buf
	text := buffer_text(b, start, end, context.temp_allocator)
	sb := strings.builder_make(context.temp_allocator)
	for r in text {
		switch op {
		case 'u': strings.write_rune(&sb, r >= 'A' && r <= 'Z' ? r + 32 : r)
		case 'U': strings.write_rune(&sb, r >= 'a' && r <= 'z' ? r - 32 : r)
		case:     strings.write_rune(&sb, toggle_case(r))
		}
	}
	changed := strings.to_string(sb)
	if changed == text do return
	delete_range(b, start, end)
	insert_text(b, start, changed)
}

join_lines :: proc(e: ^Editor, first: int, count: int) {
	b := &e.buf
	for _ in 1 ..< count {
		if first + 1 >= line_count(b) do break
		line := line_text(b, first)
		next := line_text(b, first + 1)
		lead := len(indent_of(next))
		rest := next[lead:]
		sep := " "
		if len(line) == 0 || line[len(line) - 1] == ' ' || len(rest) == 0 || rest[0] == ')' do sep = ""
		join_at := Pos{first, len(line)}
		delete_range(b, join_at, {first + 1, lead})
		insert_text(b, join_at, sep)
		e.cur = {first, len(line)}
	}
	clamp_cursor(e)
	update_want(e)
}

replace_chars :: proc(e: ^Editor, ch: rune, n: int) {
	b := &e.buf
	line := cur_line(e)
	end := e.cur.col
	for _ in 0 ..< n {
		if end >= len(line) do return // not enough characters: vim does nothing
		end = next_col(line, end)
	}
	delete_range(b, e.cur, {e.cur.line, end})
	if ch == K_ENTER {
		// like vim: the new line gets the indent, the rest loses leading blanks
		line_now := cur_line(e)
		blanks := e.cur.col
		for blanks < len(line_now) && (line_now[blanks] == ' ' || line_now[blanks] == '\t') do blanks += 1
		delete_range(b, e.cur, {e.cur.line, blanks})
		indent := e.opt.autoindent ? strings.clone(indent_of(line_now), context.temp_allocator) : ""
		insert_text(b, e.cur, strings.concatenate({"\n", indent}, context.temp_allocator))
		e.cur = {e.cur.line + 1, len(indent)}
	} else {
		buf, size := encode_rune(ch)
		s := strings.repeat(string(buf[:size]), n, context.temp_allocator)
		end_pos := insert_text(b, e.cur, s)
		e.cur.col = prev_col(cur_line(e), end_pos.col)
	}
	update_want(e)
}

put :: proc(e: ^Editor, reg: rune, after: bool, count: int) {
	r, ok := get_register(e, reg)
	if !ok || len(r.text) == 0 {
		set_error(e, "Nothing in register %c", reg == 0 ? '"' : reg)
		return
	}
	put_text(e, r.text, r.linewise, after, count)
}

put_text :: proc(e: ^Editor, raw: string, linewise: bool, after: bool, count: int) {
	b := &e.buf
	text := strings.repeat(raw, count, context.temp_allocator)
	if linewise {
		body := strings.trim_suffix(text, "\n")
		if after {
			insert_text(b, {e.cur.line, line_len(b, e.cur.line)}, strings.concatenate({"\n", body}, context.temp_allocator))
			e.cur.line += 1
		} else {
			insert_text(b, {e.cur.line, 0}, strings.concatenate({body, "\n"}, context.temp_allocator))
		}
		e.cur.col = first_nonblank(cur_line(e))
	} else {
		at := e.cur
		if after && len(cur_line(e)) > 0 do at.col = next_col(cur_line(e), at.col)
		end := insert_text(b, at, text)
		if strings.contains(text, "\n") {
			e.cur = at
		} else {
			e.cur = {end.line, prev_col(line_text(b, end.line), end.col)}
		}
	}
	clamp_cursor(e)
	update_want(e)
}

repeat_last :: proc(e: ^Editor, count: int) {
	if len(e.last_change) == 0 do return
	keys := e.last_change[:]
	if count > 0 {
		// replace the recorded count with the new one
		seq := make([dynamic]rune, context.temp_allocator)
		i := 0
		if len(keys) >= 2 && keys[0] == '"' {
			append(&seq, keys[0], keys[1])
			i = 2
		}
		for i < len(keys) && keys[i] >= '0' && keys[i] <= '9' do i += 1
		for ch in fmt.tprint(count) do append(&seq, ch)
		append(&seq, ..keys[i:])
		keys = seq[:]
	}
	saved := make([]rune, len(keys), context.temp_allocator)
	copy(saved, keys)
	replay(e, saved)
	if e.mode == .Insert do leave_insert(e) // recorded change was cut short
}

show_file_info :: proc(e: ^Editor) {
	b := &e.buf
	name := len(b.path) > 0 ? b.path : "[No Name]"
	pct := line_count(b) > 0 ? (e.cur.line + 1) * 100 / line_count(b) : 0
	set_message(e, "\"%s\"%s %d lines --%d%%--", name, modified(b) ? " [Modified]" : "", line_count(b), pct)
}

// ---------------------------------------------------------------- visual

visual_range :: proc(e: ^Editor) -> (start, end: Pos, linewise: bool) {
	b := &e.buf
	start, end = pos_order(e.visual_start, e.cur)
	if e.mode == .Visual_Line {
		return {start.line, 0}, {end.line, line_len(b, end.line)}, true
	}
	l := line_text(b, end.line)
	if len(l) == 0 && end.line + 1 < line_count(b) {
		end = {end.line + 1, 0} // selecting an empty line takes its newline
	} else {
		end.col = next_col(l, end.col)
	}
	return start, end, false
}

leave_visual :: proc(e: ^Editor) {
	e.mark_lt, e.mark_gt = pos_order(e.visual_start, e.cur)
	e.mode = .Normal
	clamp_cursor(e)
}

visual_cmd :: proc(e: ^Editor, cmd: Cmd) {
	b := &e.buf
	b.cursor_hint = e.cur
	n := max(cmd.count, 1)

	if cmd.motion == 'i' || cmd.motion == 'a' {
		s, t, linewise, ok := text_object(e, cmd.marg, cmd.motion == 'i', cmd.count)
		if !ok || s == t do return
		if linewise {
			e.mode = .Visual_Line
			e.visual_start = s
			e.cur = {t.line, 0}
			return
		}
		e.visual_start = s
		t2 := t
		if t2.col > 0 {
			t2.col = prev_col(line_text(b, t2.line), t2.col)
		} else if t2.line > s.line {
			t2 = {t2.line - 1, last_col(line_text(b, t2.line - 1))}
		}
		e.cur = t2
		return
	}
	if cmd.motion != 0 {
		target, _, ok := do_motion(e, cmd.motion, cmd.marg, cmd.count, false)
		if !ok do return
		e.cur = target
		clamp_cursor(e)
		switch cmd.motion {
		case 'j', 'k', K_UP, K_DOWN:
		case '$', K_END: e.want_vcol = max(int)
		case: update_want(e)
		}
		return
	}

	start, end, linewise := visual_range(e)
	switch cmd.action {
	case 'o', 'O':
		e.visual_start, e.cur = e.cur, e.visual_start
		update_want(e)
		return
	case 'v', 'V':
		target: Mode = cmd.action == 'v' ? .Visual : .Visual_Line
		if e.mode == target {
			leave_visual(e)
		} else {
			e.mode = target
		}
		return
	case ctrl('c'):
		leave_visual(e)
		return
	case ':':
		leave_visual(e)
		start_cmdline(e, ':', "'<,'>")
		return
	}

	leave_visual(e)
	switch cmd.action {
	case 'd', 'x', K_DEL:
		operate(e, 'd', start, end, linewise, cmd.reg, 1)
	case 'X', 'D':
		operate(e, 'd', start, end, true, cmd.reg, 1)
	case 'c', 's':
		operate(e, 'c', start, end, linewise, cmd.reg, 1)
	case 'C', 'S', 'R':
		operate(e, 'c', start, end, true, cmd.reg, 1)
	case 'y':
		operate(e, 'y', start, end, linewise, cmd.reg, 1)
	case 'Y':
		operate(e, 'y', start, end, true, cmd.reg, 1)
	case '>', '<':
		operate(e, cmd.action, start, end, true, cmd.reg, n)
	case '~', 'u', 'U':
		operate(e, cmd.action, start, end, linewise, cmd.reg, 1)
	case 'J':
		join_lines(e, start.line, max(end.line - start.line + 1, 2))
	case 'r':
		if cmd.aarg == K_ENTER do return
		text := buffer_text(b, start, end, context.temp_allocator)
		buf, size := encode_rune(cmd.aarg)
		sb := strings.builder_make(context.temp_allocator)
		for ch in text do strings.write_string(&sb, ch == '\n' ? "\n" : string(buf[:size]))
		delete_range(b, start, end)
		insert_text(b, start, strings.to_string(sb))
		e.cur = start
		clamp_cursor(e)
	case 'p', 'P':
		r, ok := get_register(e, cmd.reg)
		if !ok do return
		// replace the selection with the register; `P` keeps the register intact
		text := strings.clone(r.text, context.temp_allocator)
		text_linewise := r.linewise
		lines_before := line_count(b)
		operate(e, 'd', start, end, linewise, cmd.action == 'P' ? '_' : cmd.reg, 1)
		after: bool
		if linewise {
			after = start.line >= line_count(b) || (lines_before == end.line - start.line + 1)
			if !text_linewise {
				text_linewise = true // charwise text replacing lines goes on its own line
				text = strings.concatenate({text, "\n"}, context.temp_allocator)
			}
		} else {
			after = len(cur_line(e)) > 0 && start.col >= len(cur_line(e))
		}
		put_text(e, text, text_linewise, after, 1)
	}
}
