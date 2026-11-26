package theme

import "core:fmt"
import "core:strings"

// parse_yaml reads the block-mapping subset of YAML that theme files use:
//
//     special:
//         background: "#1b1e2c"   # comment
//     colors:
//         color3: '#8F7548'
//
// Nested maps by indentation, quoted or plain scalars, and comments.
// Sequences ("- item") and flow style ({...}) are skipped. As a convenience,
// an unquoted hex color such as  background: #1b1e2c  is read as a color
// rather than as a comment.
parse_yaml :: proc(src: string) -> (root: ^Table, err: string) {
	Frame :: struct {
		indent: int,
		table:  ^Table,
	}
	root = new_table()
	stack := make([dynamic]Frame, context.temp_allocator)
	append(&stack, Frame{-1, root})

	line_no := 0
	rest := src
	for line_raw in strings.split_lines_iterator(&rest) {
		line_no += 1
		line := strings.trim_right(line_raw, "\r \t")

		indent := 0
		for indent < len(line) && (line[indent] == ' ' || line[indent] == '\t') do indent += 1
		body := line[indent:]
		if len(body) == 0 || body[0] == '#' do continue
		if strings.has_prefix(body, "---") || strings.has_prefix(body, "...") do continue
		if body[0] == '-' || body[0] == '{' || body[0] == '[' do continue

		key, value, kerr := yaml_split(body)
		if kerr != "" {
			return nil, fmt.tprintf("yaml line %d: %s", line_no, kerr)
		}

		for len(stack) > 1 && stack[len(stack) - 1].indent >= indent {
			pop(&stack)
		}
		parent := stack[len(stack) - 1].table

		if value == "" {
			child := new_table()
			table_set(parent, key, child)
			append(&stack, Frame{indent, child})
		} else {
			table_set(parent, key, value)
		}
	}
	return root, ""
}

@(private = "file")
yaml_split :: proc(body: string) -> (key, value: string, err: string) {
	i := 0
	if body[0] == '"' || body[0] == '\'' {
		k, n, ok := yaml_quoted(body)
		if !ok do return "", "", "unterminated quoted key"
		key = k
		i = n
		for i < len(body) && body[i] == ' ' do i += 1
		if i >= len(body) || body[i] != ':' do return "", "", "expected ':' after key"
	} else {
		for {
			if i >= len(body) do return "", "", "expected 'key: value'"
			if body[i] == ':' && (i + 1 == len(body) || body[i + 1] == ' ' || body[i + 1] == '\t') do break
			i += 1
		}
		key = strings.trim_space(body[:i])
	}
	rest := strings.trim_space(body[i + 1:])
	if len(rest) == 0 do return key, "", ""

	switch rest[0] {
	case '"', '\'':
		v, _, ok := yaml_quoted(rest)
		if !ok do return "", "", "unterminated quoted value"
		return key, v, ""
	case '#':
		if looks_like_hex(rest) {
			end := 1
			for end < len(rest) && rest[end] != ' ' && rest[end] != '\t' do end += 1
			return key, rest[:end], ""
		}
		return key, "", "" // the value is a comment
	}
	if c := strings.index(rest, " #"); c >= 0 do rest = strings.trim_space(rest[:c])
	return key, rest, ""
}

// yaml_quoted parses a leading quoted string and returns its contents and
// the number of bytes consumed.
@(private = "file")
yaml_quoted :: proc(s: string) -> (text: string, consumed: int, ok: bool) {
	q := s[0]
	b := strings.builder_make()
	i := 1
	for i < len(s) {
		c := s[i]
		if q == '\'' && c == '\'' {
			if i + 1 < len(s) && s[i + 1] == '\'' {
				strings.write_byte(&b, '\'')
				i += 2
				continue
			}
			return strings.to_string(b), i + 1, true
		}
		if q == '"' && c == '"' do return strings.to_string(b), i + 1, true
		if q == '"' && c == '\\' && i + 1 < len(s) {
			i += 1
			switch s[i] {
			case 'n': strings.write_byte(&b, '\n')
			case 't': strings.write_byte(&b, '\t')
			case:     strings.write_byte(&b, s[i])
			}
			i += 1
			continue
		}
		strings.write_byte(&b, c)
		i += 1
	}
	return "", 0, false
}

@(private = "file")
looks_like_hex :: proc(s: string) -> bool {
	n := 0
	for i in 1 ..< len(s) {
		c := s[i]
		if c == ' ' || c == '\t' do break
		if !is_hex_digit(c) do return false
		n += 1
	}
	return n == 3 || n == 6 || n == 8
}
