package ve

import "core:strings"

Motion_Kind :: enum u8 {
	Exclusive, // the target character is not included (w, b, h, l)
	Inclusive, // the target character is included (e, $, f, t, %)
	Linewise, // whole lines (j, k, G, gg, dd)
}

// Keys that are motions on their own.
is_motion_key :: proc(r: rune) -> bool {
	switch r {
	case 'h', 'j', 'k', 'l', 'w', 'W', 'b', 'B', 'e', 'E', '0', '^', '$', '|', 'G',
	     ';', ',', '%', '{', '}', 'H', 'M', 'L', 'n', 'N', '*', '#', ' ', '_', '+', '-',
	     K_BS, K_ENTER, K_UP, K_DOWN, K_LEFT, K_RIGHT, K_HOME, K_END, ctrl('n'), ctrl('p'):
		return true
	}
	return false
}

// Motions that take one more key: f/t/F/T take a character, g takes g or e.
motion_needs_arg :: proc(r: rune) -> bool {
	return r == 'f' || r == 't' || r == 'F' || r == 'T' || r == 'g'
}

// do_motion computes where a motion lands from the cursor. `for_op` is true
// when the motion is the target of an operator (dw, c$, ...).
do_motion :: proc(e: ^Editor, key, arg: rune, count: int, for_op: bool) -> (target: Pos, kind: Motion_Kind, ok: bool) {
	b := &e.buf
	n := max(count, 1)
	p := e.cur
	line := cur_line(e)
	ts := e.opt.tabstop

	switch key {
	case 'h', K_LEFT, K_BS:
		if p.col == 0 do return p, .Exclusive, false
		for _ in 0 ..< n do p.col = prev_col(line, p.col)
		return p, .Exclusive, true
	case 'l', K_RIGHT, ' ':
		limit := for_op ? len(line) : last_col(line)
		if p.col >= limit do return p, .Exclusive, false
		for _ in 0 ..< n do p.col = min(next_col(line, p.col), limit)
		return p, .Exclusive, true
	case 'j', K_DOWN, ctrl('n'), 'k', K_UP, ctrl('p'):
		dir := (key == 'j' || key == K_DOWN || key == ctrl('n')) ? 1 : -1
		dest := p.line + dir * n
		if dest < 0 || dest >= line_count(b) {
			// like vim: fail only when already on the first/last line
			if p.line == clamp(dest, 0, line_count(b) - 1) do return p, .Linewise, false
			dest = clamp(dest, 0, line_count(b) - 1)
		}
		l := line_text(b, dest)
		return {dest, col_for_vcol(l, e.want_vcol, ts, false)}, .Linewise, true
	case '+', K_ENTER, '-':
		dest := p.line + (key == '-' ? -n : n)
		if dest < 0 || dest >= line_count(b) do return p, .Linewise, false
		return {dest, first_nonblank(line_text(b, dest))}, .Linewise, true
	case '_':
		if n > 1 && p.line == line_count(b) - 1 do return p, .Linewise, false
		dest := min(p.line + n - 1, line_count(b) - 1)
		return {dest, first_nonblank(line_text(b, dest))}, .Linewise, true
	case '0', K_HOME:
		return {p.line, 0}, .Exclusive, true
	case '^':
		return {p.line, first_nonblank(line)}, .Exclusive, true
	case '$', K_END:
		dest := min(p.line + n - 1, line_count(b) - 1)
		l := line_text(b, dest)
		return {dest, for_op ? last_col(l) : last_col(l)}, .Inclusive, true
	case '|':
		return {p.line, col_for_vcol(line, n - 1, ts, false)}, .Exclusive, true
	case 'G':
		dest := count > 0 ? clamp(count - 1, 0, line_count(b) - 1) : line_count(b) - 1
		return {dest, first_nonblank(line_text(b, dest))}, .Linewise, true
	case 'g':
		switch arg {
		case 'g':
			dest := count > 0 ? clamp(count - 1, 0, line_count(b) - 1) : 0
			return {dest, first_nonblank(line_text(b, dest))}, .Linewise, true
		case 'e', 'E':
			for _ in 0 ..< n do p = word_end_back(b, p, arg == 'E')
			return p, .Inclusive, true
		}
		return p, .Exclusive, false
	case 'w', 'W':
		big := key == 'W'
		for i in 0 ..< n {
			next := word_forward(b, p, big)
			// `dw` on the last word of a line stops at the line end
			if for_op && i == n - 1 && next.line > p.line && line_len(b, p.line) > 0 {
				next = {p.line, line_len(b, p.line)}
			}
			if next == p do break
			p = next
		}
		return p, .Exclusive, p != e.cur
	case 'b', 'B':
		for _ in 0 ..< n do p = word_back(b, p, key == 'B')
		return p, .Exclusive, p != e.cur
	case 'e', 'E':
		for _ in 0 ..< n do p = word_end(b, p, key == 'E')
		return p, .Inclusive, p != e.cur
	case 'f', 't', 'F', 'T':
		e.last_find = {key, arg}
		return find_char(e, key, arg, n, false)
	case ';', ',':
		if e.last_find[0] == 0 do return p, .Exclusive, false
		k := e.last_find[0]
		if key == ',' {
			switch k {
			case 'f': k = 'F'
			case 'F': k = 'f'
			case 't': k = 'T'
			case 'T': k = 't'
			}
		}
		return find_char(e, k, e.last_find[1], n, true)
	case '%':
		return match_pair(b, p)
	case '}', '{':
		dir := key == '}' ? 1 : -1
		li := p.line
		for _ in 0 ..< n {
			li += dir
			for li > 0 && li < line_count(b) - 1 && line_len(b, li) != 0 do li += dir
		}
		li = clamp(li, 0, line_count(b) - 1)
		col := 0
		if dir > 0 && li == line_count(b) - 1 && line_len(b, li) != 0 {
			col = for_op ? line_len(b, li) : last_col(line_text(b, li))
		}
		return {li, col}, .Exclusive, true
	case 'H', 'M', 'L':
		rows := min(text_rows(e), line_count(b) - e.top)
		dest: int
		switch key {
		case 'H': dest = e.top + min(n - 1, rows - 1)
		case 'L': dest = e.top + max(rows - n, 0)
		case:     dest = e.top + (rows - 1) / 2
		}
		dest = clamp(dest, 0, line_count(b) - 1)
		return {dest, first_nonblank(line_text(b, dest))}, .Linewise, true
	case 'n', 'N':
		forward := e.search.forward == (key == 'n')
		res, found := search_repeat(e, forward, n)
		return res, .Exclusive, found
	case '*', '#':
		word_start, word_end, has := word_under_cursor(e)
		if !has do return p, .Exclusive, false
		word := line[word_start:word_end]
		search_set(e, strings.concatenate({"\\b", regex_escape(word), "\\b"}, context.temp_allocator), key == '*')
		e.cur.col = word_start
		res, found := search_repeat(e, key == '*', n)
		return res, .Exclusive, found
	}
	return p, .Exclusive, false
}

// ---------------------------------------------------------------- words

// Walking characters across line boundaries: the end of a line counts as a
// blank, and an empty line counts as a word of its own (as in vim).

@(private = "file")
class_at :: proc(b: ^Buffer, p: Pos, big: bool) -> Char_Class {
	return char_class(char_at(line_text(b, p.line), p.col), big)
}

@(private = "file")
step_fwd :: proc(b: ^Buffer, p: Pos) -> (Pos, bool) {
	l := line_text(b, p.line)
	if p.col < len(l) {
		nc := next_col(l, p.col)
		if nc < len(l) do return {p.line, nc}, true
	}
	if p.line + 1 >= line_count(b) do return p, false
	return {p.line + 1, 0}, true
}

@(private = "file")
step_back :: proc(b: ^Buffer, p: Pos) -> (Pos, bool) {
	if p.col > 0 do return {p.line, prev_col(line_text(b, p.line), p.col)}, true
	if p.line == 0 do return p, false
	l := line_text(b, p.line - 1)
	return {p.line - 1, last_col(l)}, true
}

@(private = "file")
is_empty_line :: proc(b: ^Buffer, li: int) -> bool {return line_len(b, li) == 0}

word_forward :: proc(b: ^Buffer, start: Pos, big: bool) -> Pos {
	p := start
	l := line_text(b, p.line)
	if p.col < len(l) {
		cls := class_at(b, p, big)
		if cls != .Blank {
			for p.col < len(l) && class_at(b, p, big) == cls do p.col = next_col(l, p.col)
		}
	}
	for {
		l = line_text(b, p.line)
		if p.col >= len(l) {
			if p.line + 1 >= line_count(b) do return {p.line, last_col(l)}
			p = {p.line + 1, 0}
			if is_empty_line(b, p.line) do return p
			continue
		}
		if class_at(b, p, big) != .Blank do return p
		p.col = next_col(l, p.col)
	}
}

word_end :: proc(b: ^Buffer, start: Pos, big: bool) -> Pos {
	p, ok := step_fwd(b, start)
	if !ok do return start
	for class_at(b, p, big) == .Blank {
		p, ok = step_fwd(b, p)
		if !ok do return p
	}
	cls := class_at(b, p, big)
	for {
		nxt, more := step_fwd(b, p)
		if !more || nxt.line != p.line || class_at(b, nxt, big) != cls do return p
		p = nxt
	}
}

word_back :: proc(b: ^Buffer, start: Pos, big: bool) -> Pos {
	p, ok := step_back(b, start)
	if !ok do return start
	for class_at(b, p, big) == .Blank && !is_empty_line(b, p.line) {
		p, ok = step_back(b, p)
		if !ok do return p
	}
	if is_empty_line(b, p.line) do return p
	cls := class_at(b, p, big)
	for p.col > 0 {
		prv := Pos{p.line, prev_col(line_text(b, p.line), p.col)}
		if class_at(b, prv, big) != cls do break
		p = prv
	}
	return p
}

word_end_back :: proc(b: ^Buffer, start: Pos, big: bool) -> Pos {
	p := start
	cls := class_at(b, p, big)
	ok: bool
	// leave the current word
	for class_at(b, p, big) == cls && cls != .Blank {
		p, ok = step_back(b, p)
		if !ok do return p
		if p.line != start.line do break
	}
	for class_at(b, p, big) == .Blank && !is_empty_line(b, p.line) {
		p, ok = step_back(b, p)
		if !ok do return p
	}
	return p
}

word_under_cursor :: proc(e: ^Editor) -> (start, end: int, ok: bool) {
	line := cur_line(e)
	c := e.cur.col
	// like vim: use the first keyword at or after the cursor
	for c < len(line) && !is_word_rune(char_at(line, c)) do c = next_col(line, c)
	if c >= len(line) do return 0, 0, false
	start, end = c, c
	for start > 0 && is_word_rune(char_at(line, prev_col(line, start))) do start = prev_col(line, start)
	for end < len(line) && is_word_rune(char_at(line, end)) do end = next_col(line, end)
	return start, end, true
}

// ---------------------------------------------------------------- f t F T %

@(private = "file")
find_char :: proc(e: ^Editor, key, ch: rune, count: int, repeat: bool) -> (Pos, Motion_Kind, bool) {
	line := cur_line(e)
	p := e.cur
	col := p.col
	forward := key == 'f' || key == 't'
	till := key == 't' || key == 'T'
	found := 0
	c := col
	// `;` after t/T must skip the char right next to the cursor
	if repeat && till {
		c = forward ? next_col(line, c) : prev_col(line, c)
	}
	for found < count {
		if forward {
			c = next_col(line, c)
			if c >= len(line) do return p, .Inclusive, false
		} else {
			if c == 0 do return p, .Exclusive, false
			c = prev_col(line, c)
		}
		if char_at(line, c) == ch do found += 1
	}
	if till do c = forward ? prev_col(line, c) : next_col(line, c)
	return {p.line, c}, forward ? .Inclusive : .Exclusive, true
}

PAIRS :: "()[]{}"

@(private = "file")
match_pair :: proc(b: ^Buffer, start: Pos) -> (Pos, Motion_Kind, bool) {
	line := line_text(b, start.line)
	c := start.col
	for c < len(line) && strings.index_byte(PAIRS, line[c]) < 0 do c += 1
	if c >= len(line) do return start, .Inclusive, false
	pairs := PAIRS
	idx := strings.index_byte(pairs, line[c])
	open, close := pairs[idx &~ 1], pairs[idx | 1]
	if idx % 2 == 0 {
		p, ok := scan_pair(b, {start.line, c}, open, close, true)
		return p, .Inclusive, ok
	}
	p, ok := scan_pair(b, {start.line, c}, close, open, false)
	return p, .Inclusive, ok
}

// scan_pair finds the bracket that balances the one at `from`.
scan_pair :: proc(b: ^Buffer, from: Pos, self, other: u8, forward: bool) -> (Pos, bool) {
	depth := 0
	li, c := from.line, from.col
	for {
		l := line_text(b, li)
		for c >= 0 && c < len(l) {
			ch := l[c]
			if ch == self do depth += 1
			if ch == other {
				depth -= 1
				if depth == 0 do return {li, c}, true
			}
			c += forward ? 1 : -1
		}
		li += forward ? 1 : -1
		if li < 0 || li >= line_count(b) do return from, false
		c = forward ? 0 : line_len(b, li) - 1
	}
}

// ---------------------------------------------------------------- text objects

// text_object returns [start, end) for iw, aw, i", a(, iB, ...
// For linewise objects (ip, ap) start.line..end.line are whole lines.
text_object :: proc(e: ^Editor, obj: rune, inner: bool, count: int) -> (start, end: Pos, linewise: bool, ok: bool) {
	b := &e.buf
	line := cur_line(e)
	li := e.cur.line
	switch obj {
	case 'w', 'W':
		big := obj == 'W'
		if len(line) == 0 do return {li, 0}, {li, 0}, false, false
		s, t := e.cur.col, e.cur.col
		cls := char_class(char_at(line, s), big)
		for s > 0 && char_class(char_at(line, prev_col(line, s)), big) == cls do s = prev_col(line, s)
		for t < len(line) && char_class(char_at(line, t), big) == cls do t = next_col(line, t)
		if !inner {
			// include trailing blanks, or leading ones if there are none after
			t2 := t
			for t2 < len(line) && char_class(char_at(line, t2), big) == .Blank do t2 = next_col(line, t2)
			if t2 > t && cls != .Blank {
				t = t2
			} else {
				for s > 0 && char_class(char_at(line, prev_col(line, s)), big) == .Blank do s = prev_col(line, s)
			}
		}
		for _ in 1 ..< max(count, 1) {
			if t >= len(line) do break
			cls2 := char_class(char_at(line, t), big)
			for t < len(line) && char_class(char_at(line, t), big) == cls2 do t = next_col(line, t)
		}
		return {li, s}, {li, t}, false, true
	case '"', '\'', '`':
		q := u8(obj)
		// the quotes around (or after) the cursor, on this line
		quotes := make([dynamic]int, context.temp_allocator)
		for i in 0 ..< len(line) {
			if line[i] == q && (i == 0 || line[i - 1] != '\\') do append(&quotes, i)
		}
		for i := 0; i + 1 < len(quotes); i += 2 {
			a, z := quotes[i], quotes[i + 1]
			if e.cur.col <= z {
				if inner do return {li, a + 1}, {li, z}, false, true
				// a" takes trailing blanks, or leading ones when there are none
				s, t := a, z + 1
				for t < len(line) && (line[t] == ' ' || line[t] == '\t') do t += 1
				if t == z + 1 {
					for s > 0 && (line[s - 1] == ' ' || line[s - 1] == '\t') do s -= 1
				}
				return {li, s}, {li, t}, false, true
			}
		}
		return {}, {}, false, false
	case 'p':
		// a paragraph: lines that are all blank or all non-blank
		blank :: proc(b: ^Buffer, li: int) -> bool {return strings.trim_space(line_text(b, li)) == ""}
		kind := blank(b, li)
		s, t := li, li
		for s > 0 && blank(b, s - 1) == kind do s -= 1
		for t + 1 < line_count(b) && blank(b, t + 1) == kind do t += 1
		for _ in 1 ..< max(count, 1) {
			if t + 1 >= line_count(b) do break
			k2 := blank(b, t + 1)
			for t + 1 < line_count(b) && blank(b, t + 1) == k2 do t += 1
		}
		if !inner {
			t2 := t
			for t2 + 1 < line_count(b) && blank(b, t2 + 1) != kind do t2 += 1
			if t2 > t && !kind {
				t = t2
			} else {
				for s > 0 && blank(b, s - 1) != kind do s -= 1
			}
		}
		return {s, 0}, {t, line_len(b, t)}, true, true
	case '(', ')', 'b', '[', ']', '{', '}', 'B', '<', '>':
		open, close: u8
		switch obj {
		case '(', ')', 'b': open, close = '(', ')'
		case '[', ']':      open, close = '[', ']'
		case '<', '>':      open, close = '<', '>'
		case:               open, close = '{', '}'
		}
		// find the enclosing open bracket (the cursor may be on it); if there
		// is none, use the next pair on this line (as vim 9 does)
		o := e.cur
		depth := 0
		search: for {
			l := line_text(b, o.line)
			if o.col < len(l) {
				ch := l[o.col]
				if ch == close && o != e.cur do depth += 1
				if ch == open {
					if depth == 0 do break
					depth -= 1
				}
			}
			if o.col > 0 {
				o.col -= 1
			} else {
				if o.line == 0 {
					fwd := strings.index_byte(line[e.cur.col:], open)
					if fwd < 0 do return {}, {}, false, false
					o = {li, e.cur.col + fwd}
					break search
				}
				o.line -= 1
				o.col = max(line_len(b, o.line) - 1, 0)
			}
		}
		z, found := scan_pair(b, o, open, close, true)
		if !found do return {}, {}, false, false
		if !inner do return o, {z.line, z.col + 1}, false, true
		s := Pos{o.line, o.col + 1}
		t := z
		// `di{` on a block whose braces sit on their own lines works on the
		// lines between them (linewise), like vim
		if s.col >= line_len(b, s.line) && s.line < z.line && strings.trim_space(line_text(b, z.line)[:z.col]) == "" {
			if z.line - 1 < s.line + 1 do return s, s, false, true // empty block
			return {s.line + 1, 0}, {z.line - 1, line_len(b, z.line - 1)}, true, true
		}
		if s.col >= line_len(b, s.line) && s.line < z.line do s = {s.line + 1, 0}
		if z.line > s.line && strings.trim_space(line_text(b, z.line)[:z.col]) == "" {
			t = {z.line - 1, line_len(b, z.line - 1)}
		}
		return s, t, false, true
	}
	return {}, {}, false, false
}
