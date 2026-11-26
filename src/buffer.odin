package ve

import "core:os"
import "core:strings"

// A position in the buffer. `col` is a byte offset into the line, always on
// a UTF-8 boundary. col == len(line) means "just past the last character".
Pos :: struct {
	line, col: int,
}

pos_less :: proc(a, b: Pos) -> bool {
	return a.line < b.line || (a.line == b.line && a.col < b.col)
}

pos_order :: proc(a, b: Pos) -> (lo, hi: Pos) {
	return pos_less(b, a) ? b : a, pos_less(b, a) ? a : b
}

// The buffer stores text as an array of lines, the same model vim uses.
// Every change goes through insert_text and delete_range, which is what makes
// undo, redo and dot-repeat simple: there are only two kinds of edit.
Buffer :: struct {
	lines:       [dynamic][dynamic]u8,
	path:        string,
	crlf:        bool, // file used \r\n line endings
	version:     int, // bumped on every change; caches compare against it
	undo_stack:  [dynamic]Undo_Group,
	redo_stack:  [dynamic]Undo_Group,
	pending:     Undo_Group, // edits not yet committed as one undo step
	cursor_hint: Pos, // cursor before the current command, saved with undo
	next_id:     int,
	saved_id:    int, // id of the undo step that matches the file on disk
	replaying:   bool, // true while applying undo/redo (don't record)
}

Edit_Kind :: enum u8 {
	Insert,
	Delete,
}

Edit :: struct {
	kind: Edit_Kind,
	pos:  Pos,
	text: string,
}

Undo_Group :: struct {
	id:     int,
	edits:  [dynamic]Edit,
	cursor: Pos,
}

buffer_init :: proc(b: ^Buffer) {
	clear(&b.lines)
	append(&b.lines, make([dynamic]u8))
	b.version += 1
}

buffer_destroy :: proc(b: ^Buffer) {
	for &l in b.lines do delete(l)
	delete(b.lines)
	for &g in b.undo_stack do group_free(&g)
	for &g in b.redo_stack do group_free(&g)
	group_free(&b.pending)
	delete(b.undo_stack)
	delete(b.redo_stack)
	delete(b.path)
}

line_count :: proc(b: ^Buffer) -> int {return len(b.lines)}

line_text :: proc(b: ^Buffer, i: int) -> string {
	return string(b.lines[i][:])
}

line_len :: proc(b: ^Buffer, i: int) -> int {return len(b.lines[i])}

modified :: proc(b: ^Buffer) -> bool {
	return len(b.pending.edits) > 0 || current_id(b) != b.saved_id
}

@(private = "file")
current_id :: proc(b: ^Buffer) -> int {
	return len(b.undo_stack) > 0 ? b.undo_stack[len(b.undo_stack) - 1].id : 0
}

// ---------------------------------------------------------------- file I/O

// buffer_load replaces the contents with the file at path. A missing file is
// not an error: it starts an empty buffer that will be created on :w.
buffer_load :: proc(b: ^Buffer, path: string) -> (is_new: bool, err: string) {
	data, rerr := os.read_entire_file(path, context.allocator)
	if rerr != nil {
		if !os.exists(path) {
			buffer_reset(b, path)
			return true, ""
		}
		return false, os.error_string(rerr)
	}
	defer delete(data)

	buffer_reset(b, path)
	clear(&b.lines)
	text := string(data)
	b.crlf = strings.contains(text, "\r\n")
	if strings.has_suffix(text, "\n") do text = text[:len(text) - 1]
	for line in split_lines(text, context.temp_allocator) {
		l := make([dynamic]u8, 0, len(line))
		append(&l, strings.trim_suffix(line, "\r"))
		append(&b.lines, l)
	}
	if len(b.lines) == 0 do append(&b.lines, make([dynamic]u8))
	return false, ""
}

@(private = "file")
buffer_reset :: proc(b: ^Buffer, path: string) {
	for &l in b.lines do delete(l)
	clear(&b.lines)
	append(&b.lines, make([dynamic]u8))
	for &g in b.undo_stack do group_free(&g)
	for &g in b.redo_stack do group_free(&g)
	clear(&b.undo_stack)
	clear(&b.redo_stack)
	group_free(&b.pending)
	b.saved_id = 0
	b.crlf = false
	if raw_data(b.path) != raw_data(path) {
		delete(b.path)
		b.path = strings.clone(path)
	}
	b.version += 1
}

buffer_save :: proc(b: ^Buffer, path: string) -> (bytes: int, err: string) {
	sb := strings.builder_make()
	defer strings.builder_destroy(&sb)
	eol := b.crlf ? "\r\n" : "\n"
	for l in b.lines {
		strings.write_bytes(&sb, l[:])
		strings.write_string(&sb, eol)
	}
	if werr := os.write_entire_file(path, sb.buf[:]); werr != nil {
		return 0, os.error_string(werr)
	}
	undo_commit(b)
	b.saved_id = current_id(b)
	return len(sb.buf), ""
}

// ---------------------------------------------------------------- editing

// buffer_text returns a copy of the text in [start, end).
buffer_text :: proc(b: ^Buffer, start, end: Pos, allocator := context.allocator) -> string {
	lo, hi := pos_order(start, end)
	sb := strings.builder_make(allocator)
	for li in lo.line ..= hi.line {
		if li >= len(b.lines) do break
		l := b.lines[li][:]
		from := li == lo.line ? lo.col : 0
		to := li == hi.line ? min(hi.col, len(l)) : len(l)
		if from < to do strings.write_bytes(&sb, l[from:to])
		if li != hi.line do strings.write_byte(&sb, '\n')
	}
	return strings.to_string(sb)
}

// insert_text inserts text (which may contain '\n') and returns the position
// just after it.
insert_text :: proc(b: ^Buffer, pos: Pos, text: string) -> Pos {
	if len(text) == 0 do return pos
	record(b, .Insert, pos, text)

	line := &b.lines[pos.line]
	tail := make([dynamic]u8, 0, len(line) - pos.col)
	append(&tail, ..line[pos.col:])
	resize(line, pos.col)

	cur := pos.line
	for chunk, i in split_lines(text, context.temp_allocator) {
		if i == 0 {
			append(&b.lines[cur], chunk)
		} else {
			cur += 1
			l := make([dynamic]u8, 0, len(chunk))
			append(&l, chunk)
			inject_at(&b.lines, cur, l)
		}
	}
	end := Pos{cur, len(b.lines[cur])}
	append(&b.lines[cur], ..tail[:])
	delete(tail)
	b.version += 1
	return end
}

// delete_range removes [start, end) and returns what was removed
// (allocated with the temp allocator, valid until the next frame).
delete_range :: proc(b: ^Buffer, start, end: Pos) -> string {
	lo, hi := pos_order(start, end)
	hi = clamp_pos(b, hi)
	lo = clamp_pos(b, lo)
	if lo == hi do return ""
	text := buffer_text(b, lo, hi, context.temp_allocator)
	record(b, .Delete, lo, text)

	if lo.line == hi.line {
		remove_range(&b.lines[lo.line], lo.col, hi.col)
	} else {
		first := &b.lines[lo.line]
		resize(first, lo.col)
		append(first, ..b.lines[hi.line][hi.col:])
		for li in lo.line + 1 ..= hi.line do delete(b.lines[li])
		remove_range(&b.lines, lo.line + 1, hi.line + 1)
	}
	b.version += 1
	return text
}

clamp_pos :: proc(b: ^Buffer, p: Pos) -> Pos {
	if p.line < 0 do return {0, 0}
	if p.line >= len(b.lines) {
		last := len(b.lines) - 1
		return {last, len(b.lines[last])}
	}
	return {p.line, clamp(p.col, 0, len(b.lines[p.line]))}
}

// split_lines splits on '\n', keeping empty pieces (including a trailing one):
// "a\n" -> {"a", ""}. strings.split_iterator drops that trailing piece.
split_lines :: proc(text: string, allocator := context.allocator) -> []string {
	out := make([dynamic]string, 0, strings.count(text, "\n") + 1, allocator)
	rest := text
	for {
		i := strings.index_byte(rest, '\n')
		if i < 0 {
			append(&out, rest)
			break
		}
		append(&out, rest[:i])
		rest = rest[i + 1:]
	}
	return out[:]
}

// text_end is where text ends when inserted at pos.
text_end :: proc(pos: Pos, text: string) -> Pos {
	nl := strings.count(text, "\n")
	if nl == 0 do return {pos.line, pos.col + len(text)}
	return {pos.line + nl, len(text) - strings.last_index_byte(text, '\n') - 1}
}

// ---------------------------------------------------------------- undo

@(private = "file")
record :: proc(b: ^Buffer, kind: Edit_Kind, pos: Pos, text: string) {
	if b.replaying do return
	if len(b.pending.edits) == 0 do b.pending.cursor = b.cursor_hint
	append(&b.pending.edits, Edit{kind, pos, strings.clone(text)})
	for &g in b.redo_stack do group_free(&g)
	clear(&b.redo_stack)
}

// undo_commit closes the current undo step. The editor calls it whenever a
// command finishes in normal mode, so one command (or one insert) = one undo.
undo_commit :: proc(b: ^Buffer) {
	if len(b.pending.edits) == 0 do return
	b.next_id += 1
	b.pending.id = b.next_id
	append(&b.undo_stack, b.pending)
	b.pending = {}
}

undo :: proc(b: ^Buffer) -> (cursor: Pos, ok: bool) {
	undo_commit(b)
	if len(b.undo_stack) == 0 do return {}, false
	g := pop(&b.undo_stack)
	b.replaying = true
	#reverse for e in g.edits {
		switch e.kind {
		case .Insert: delete_range(b, e.pos, text_end(e.pos, e.text))
		case .Delete: insert_text(b, e.pos, e.text)
		}
	}
	b.replaying = false
	append(&b.redo_stack, g)
	return g.cursor, true
}

redo :: proc(b: ^Buffer) -> (cursor: Pos, ok: bool) {
	if len(b.redo_stack) == 0 do return {}, false
	g := pop(&b.redo_stack)
	b.replaying = true
	for e in g.edits {
		switch e.kind {
		case .Insert: insert_text(b, e.pos, e.text)
		case .Delete: delete_range(b, e.pos, text_end(e.pos, e.text))
		}
	}
	b.replaying = false
	append(&b.undo_stack, g)
	return g.edits[0].pos, true
}

@(private = "file")
group_free :: proc(g: ^Undo_Group) {
	for e in g.edits do delete(e.text)
	delete(g.edits)
	g.edits = nil
}
