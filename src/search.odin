package ve

import "core:strings"
import "core:text/regex"

// Search uses Odin's core:text/regex (syntax close to vim's \v "very magic"
// mode: ( ) | + ? {n,m} \b \d \w ...). If a pattern does not compile, it is
// searched for as plain text instead.
Search :: struct {
	pattern: string,
	forward: bool,
	hl_on:   bool, // false after :noh until the next search
	re:      regex.Regular_Expression,
	has_re:  bool,
	icase:   bool,
	cap:     regex.Capture,
	has_cap: bool,
}

search_destroy :: proc(s: ^Search) {
	if s.has_re do regex.destroy_regex(s.re)
	if s.has_cap do regex.destroy_capture(s.cap)
	delete(s.pattern)
}

// search_set makes `pattern` the current search (used by / ? * # and :s).
search_set :: proc(e: ^Editor, pattern: string, forward: bool) {
	s := &e.search
	if s.pattern != pattern {
		old := s.pattern
		s.pattern = strings.clone(pattern)
		delete(old)
	}
	s.forward = forward
	s.hl_on = true
	search_compile(e)
}

search_compile :: proc(e: ^Editor) {
	s := &e.search
	if s.has_re {
		regex.destroy_regex(s.re)
		s.has_re = false
	}
	if !s.has_cap {
		s.cap = regex.preallocate_capture()
		s.has_cap = true
	}
	s.icase = use_icase(e, s.pattern)
	re, err := compile_pattern(s.pattern, s.icase)
	if err == nil {
		s.re = re
		s.has_re = true
	}
}

use_icase :: proc(e: ^Editor, pattern: string) -> bool {
	if !e.opt.ignorecase do return false
	if e.opt.smartcase {
		for r in pattern do if r >= 'A' && r <= 'Z' do return false
	}
	return true
}

compile_pattern :: proc(pattern: string, icase: bool) -> (regex.Regular_Expression, regex.Error) {
	flags: regex.Flags = {.Unicode}
	if icase do flags += {.Case_Insensitive}
	return regex.create(pattern, flags)
}

regex_escape :: proc(s: string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for r in s {
		if strings.index_rune("\\^$.|?*+()[]{}", r) >= 0 do strings.write_byte(&sb, '\\')
		strings.write_rune(&sb, r)
	}
	return strings.to_string(sb)
}

// find_in_line returns the first match in `line` that starts at or after `from`.
find_in_line :: proc(e: ^Editor, line: string, from: int) -> (start, end: int, ok: bool) {
	s := &e.search
	if len(s.pattern) == 0 || from > len(line) do return 0, 0, false

	if !s.has_re {
		hay := line[from:]
		idx: int
		if s.icase {
			idx = strings.index(strings.to_lower(hay, context.temp_allocator), strings.to_lower(s.pattern, context.temp_allocator))
		} else {
			idx = strings.index(hay, s.pattern)
		}
		if idx < 0 do return 0, 0, false
		return from + idx, from + idx + len(s.pattern), true
	}

	off := from
	for off <= len(line) {
		if off > 0 && strings.has_prefix(s.pattern, "^") do return 0, 0, false
		_, matched := regex.match_with_preallocated_capture(s.re, line[off:], &s.cap)
		if !matched do return 0, 0, false
		ms, me := off + s.cap.pos[0][0], off + s.cap.pos[0][1]
		// matching on a slice makes its start look like a word boundary
		if ms == off && off > 0 && strings.has_prefix(s.pattern, "\\b") &&
		   is_word_rune(char_at(line, prev_col(line, off))) && is_word_rune(char_at(line, off)) {
			if off >= len(line) do return 0, 0, false
			off = next_col(line, off)
			continue
		}
		return ms, me, true
	}
	return 0, 0, false
}

// line_matches collects all non-empty matches on a line (for highlighting).
line_matches :: proc(e: ^Editor, line: string, out: ^[dynamic][2]int) {
	clear(out)
	off := 0
	for off <= len(line) && len(out) < 256 {
		s, t, ok := find_in_line(e, line, off)
		if !ok do break
		if t > s do append(out, [2]int{s, t})
		off = t > s ? t : next_col(line, s)
		if s >= len(line) do break
	}
}

// search_from finds the next match after (or before) `from`, wrapping around.
search_from :: proc(e: ^Editor, from: Pos, forward: bool) -> (p: Pos, ok: bool, wrapped: bool) {
	b := &e.buf
	n := line_count(b)
	if forward {
		for i in 0 ..= n {
			li := (from.line + i) % n
			line := line_text(b, li)
			start := 0
			if i == 0 {
				if from.col >= len(line) do continue
				start = next_col(line, from.col)
			}
			if s, _, found := find_in_line(e, line, start); found {
				if i == n && s > from.col do return {}, false, false
				return {li, s}, true, from.line + i >= n
			}
		}
		return {}, false, false
	}
	for i in 0 ..= n {
		li := ((from.line - i) % n + n) % n
		line := line_text(b, li)
		limit := (i == 0) ? from.col : len(line) + 1
		best := -1
		off := 0
		for {
			s, t, found := find_in_line(e, line, off)
			if !found || s >= limit do break
			best = s
			off = t > s ? t : next_col(line, s)
			if s >= len(line) do break
		}
		if best >= 0 do return {li, best}, true, from.line - i < 0
	}
	return {}, false, false
}

// search_repeat runs the current search n times from the cursor (n / N).
search_repeat :: proc(e: ^Editor, forward: bool, n: int) -> (Pos, bool) {
	if len(e.search.pattern) == 0 {
		set_error(e, "No previous search pattern")
		return e.cur, false
	}
	e.search.hl_on = true
	p := e.cur
	any_wrap := false
	for _ in 0 ..< max(n, 1) {
		next, ok, wrapped := search_from(e, p, forward)
		if !ok {
			set_error(e, "Pattern not found: %s", e.search.pattern)
			return e.cur, false
		}
		any_wrap ||= wrapped
		p = next
	}
	if any_wrap do set_message(e, forward ? "search hit BOTTOM, continuing at TOP" : "search hit TOP, continuing at BOTTOM")
	return p, true
}
