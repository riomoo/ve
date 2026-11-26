package theme

import "core:fmt"
import "core:strings"

// parse_scheme reads a theme written as Scheme data, so a Guile user can keep
// themes in the same language as the rest of their config. It is read, never
// evaluated. All of these shapes are accepted and can be mixed:
//
//     (theme
//       (special (background "#1b1e2c") (foreground "#bfbcb7"))
//       (colors  (color3 . "#8F7548"))              ; dotted pairs
//       (roles   (keyword color13)))                 ; symbols name palette entries
//
//     (define surface '((ink1 . "#232637") (ink2 . "#2B2F42")))   ; alists
//     (define background "#1b1e2c")
//
// Comments: ; line, #| block |#, and #; datum.
parse_scheme :: proc(src: string) -> (root: ^Table, err: string) {
	p := Sx_Parser{src = src, line = 1}
	forms := make([dynamic]^Sx)
	for {
		sx, perr, done := sx_read(&p)
		if perr != "" do return nil, perr
		if done do break
		if sx != nil do append(&forms, sx)
	}

	root = new_table()
	sx_entries_into(root, forms[:])

	// Unwrap a single (theme ...) / (define theme '(...)) wrapper.
	if len(root.entries) == 1 {
		for k, v in root.entries {
			if t, is_table := v.(^Table); is_table && (k == "theme" || k == "ve-theme" || k == "define-theme") {
				return t, ""
			}
		}
	}
	return root, ""
}

@(private = "file")
Sx_Kind :: enum u8 {
	Symbol,
	String,
	List,
}

@(private = "file")
Sx :: struct {
	kind:  Sx_Kind,
	text:  string,
	items: [dynamic]^Sx,
}

@(private = "file")
Sx_Parser :: struct {
	src:  string,
	pos:  int,
	line: int,
}

@(private = "file")
sx_error :: proc(p: ^Sx_Parser, msg: string) -> string {
	return fmt.tprintf("scheme line %d: %s", p.line, msg)
}

@(private = "file")
skip_space :: proc(p: ^Sx_Parser) -> string {
	for p.pos < len(p.src) {
		c := p.src[p.pos]
		switch {
		case c == '\n':
			p.line += 1
			p.pos += 1
		case c == ' ' || c == '\t' || c == '\r':
			p.pos += 1
		case c == ';':
			for p.pos < len(p.src) && p.src[p.pos] != '\n' do p.pos += 1
		case c == '#' && p.pos + 1 < len(p.src) && p.src[p.pos + 1] == '|':
			depth := 1
			p.pos += 2
			for p.pos < len(p.src) && depth > 0 {
				if p.src[p.pos] == '\n' do p.line += 1
				if strings.has_prefix(p.src[p.pos:], "|#") {
					depth -= 1
					p.pos += 2
				} else if strings.has_prefix(p.src[p.pos:], "#|") {
					depth += 1
					p.pos += 2
				} else {
					p.pos += 1
				}
			}
			if depth > 0 do return sx_error(p, "unterminated #| comment")
		case c == '#' && p.pos + 1 < len(p.src) && p.src[p.pos + 1] == ';':
			p.pos += 2
			_, err, _ := sx_read(p) // discard the next datum
			if err != "" do return err
		case:
			return ""
		}
	}
	return ""
}

// sx_read returns the next datum, or done=true at end of input.
@(private = "file")
sx_read :: proc(p: ^Sx_Parser) -> (sx: ^Sx, err: string, done: bool) {
	if e := skip_space(p); e != "" do return nil, e, false
	if p.pos >= len(p.src) do return nil, "", true

	c := p.src[p.pos]
	switch c {
	case '(', '[':
		close: u8 = c == '(' ? ')' : ']'
		p.pos += 1
		list := new(Sx)
		list.kind = .List
		for {
			if e := skip_space(p); e != "" do return nil, e, false
			if p.pos >= len(p.src) do return nil, sx_error(p, "missing ')'"), false
			if p.src[p.pos] == close {
				p.pos += 1
				return list, "", false
			}
			item, ierr, idone := sx_read(p)
			if ierr != "" do return nil, ierr, false
			if idone do return nil, sx_error(p, "missing ')'"), false
			append(&list.items, item)
		}
	case ')', ']':
		return nil, sx_error(p, "unexpected ')'"), false
	case '\'', '`', ',':
		p.pos += 1
		if c == ',' && p.pos < len(p.src) && p.src[p.pos] == '@' do p.pos += 1
		inner, ierr, idone := sx_read(p)
		if ierr != "" do return nil, ierr, false
		if idone do return nil, sx_error(p, "quote at end of input"), false
		q := new(Sx)
		q.kind = .List
		head := new(Sx)
		head^ = {kind = .Symbol, text = "quote"}
		append(&q.items, head, inner)
		return q, "", false
	case '"':
		p.pos += 1
		b := strings.builder_make()
		for {
			if p.pos >= len(p.src) do return nil, sx_error(p, "unterminated string"), false
			ch := p.src[p.pos]
			p.pos += 1
			if ch == '"' do break
			if ch == '\n' do p.line += 1
			if ch == '\\' && p.pos < len(p.src) {
				ch = p.src[p.pos]
				p.pos += 1
				switch ch {
				case 'n': ch = '\n'
				case 't': ch = '\t'
				}
			}
			strings.write_byte(&b, ch)
		}
		s := new(Sx)
		s^ = {kind = .String, text = strings.to_string(b)}
		return s, "", false
	}

	start := p.pos
	for p.pos < len(p.src) {
		ch := p.src[p.pos]
		if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' || ch == '(' || ch == ')' ||
		   ch == '[' || ch == ']' || ch == '"' || ch == ';' {
			break
		}
		p.pos += 1
	}
	s := new(Sx)
	s^ = {kind = .Symbol, text = p.src[start:p.pos]}
	return s, "", false
}

@(private = "file")
unquote :: proc(sx: ^Sx) -> ^Sx {
	s := sx
	for s.kind == .List && len(s.items) == 2 && s.items[0].kind == .Symbol &&
	    (s.items[0].text == "quote" || s.items[0].text == "quasiquote") {
		s = s.items[1]
	}
	return s
}

@(private = "file")
sx_entries_into :: proc(t: ^Table, items: []^Sx) {
	for raw in items {
		item := unquote(raw)
		if item.kind != .List do continue
		key, value, ok := sx_entry(item)
		if ok do table_set(t, key, value)
	}
}

// sx_entry turns (key value), (key . value), (key (k v) ...) or
// (define key value) into one named entry.
@(private = "file")
sx_entry :: proc(list: ^Sx) -> (key: string, value: Value, ok: bool) {
	items := list.items[:]
	if len(items) == 0 || items[0].kind == .List do return
	if items[0].kind == .Symbol && (items[0].text == "define" || items[0].text == "set!") {
		items = items[1:]
	}
	if len(items) < 2 || items[0].kind == .List do return
	key = items[0].text

	rest := make([dynamic]^Sx, context.temp_allocator)
	for it in items[1:] {
		if it.kind == .Symbol && it.text == "." do continue
		append(&rest, unquote(it))
	}
	if len(rest) == 0 do return

	if len(rest) == 1 {
		v := rest[0]
		if v.kind != .List do return key, v.text, true
		child := new_table()
		// (special (background "#..")) holds one entry form, while
		// '((ink1 . "#..") ...) is a list of entry forms.
		if len(v.items) > 0 && unquote(v.items[0]).kind != .List {
			sx_entries_into(child, rest[:])
		} else {
			sx_entries_into(child, v.items[:])
		}
		return key, child, true
	}

	child := new_table()
	sx_entries_into(child, rest[:])
	return key, child, true
}
