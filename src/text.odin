package ve

import "core:unicode/utf8"
import "term"

// Small helpers for moving through UTF-8 lines and measuring screen columns.

char_at :: proc(line: string, col: int) -> rune {
	if col < 0 || col >= len(line) do return 0
	r, _ := utf8.decode_rune_in_string(line[col:])
	return r
}

next_col :: proc(line: string, col: int) -> int {
	if col >= len(line) do return len(line)
	_, size := utf8.decode_rune_in_string(line[col:])
	return col + max(size, 1)
}

prev_col :: proc(line: string, col: int) -> int {
	if col <= 0 do return 0
	_, size := utf8.decode_last_rune_in_string(line[:col])
	return col - max(size, 1)
}

// last_col is the start of the last character (0 for an empty line): where
// the cursor may sit in normal mode.
last_col :: proc(line: string) -> int {
	return len(line) == 0 ? 0 : prev_col(line, len(line))
}

first_nonblank :: proc(line: string) -> int {
	for i in 0 ..< len(line) {
		if line[i] != ' ' && line[i] != '\t' do return i
	}
	return last_col(line)
}

indent_of :: proc(line: string) -> string {
	i := 0
	for i < len(line) && (line[i] == ' ' || line[i] == '\t') do i += 1
	return line[:i]
}

Char_Class :: enum u8 {
	Blank,
	Punct,
	Word,
}

char_class :: proc(r: rune, big: bool) -> Char_Class {
	if r == ' ' || r == '\t' || r == 0 do return .Blank
	if big do return .Word
	if is_word_rune(r) do return .Word
	return .Punct
}

is_word_rune :: proc(r: rune) -> bool {
	return (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') || r == '_' || r >= 0x80
}

// display_width of one rune at screen column vcol.
display_width :: proc(r: rune, vcol: int, tabstop: int) -> int {
	if r == '\t' do return tabstop - vcol % tabstop
	if r < 0x20 || r == 0x7f do return 2 // shown as ^X
	return term.rune_width(r)
}

// vcol_of: screen column of byte offset `col`.
vcol_of :: proc(line: string, col: int, tabstop: int) -> int {
	v := 0
	for r, i in line {
		if i >= col do break
		v += display_width(r, v, tabstop)
	}
	return v
}

// col_for_vcol: the character covering screen column `want`, clamped to the
// line. With past_end, the cursor may land one past the last character.
col_for_vcol :: proc(line: string, want: int, tabstop: int, past_end: bool) -> int {
	v := 0
	for r, i in line {
		w := display_width(r, v, tabstop)
		if v + w > want do return i
		v += w
	}
	return past_end ? len(line) : last_col(line)
}

toggle_case :: proc(r: rune) -> rune {
	if r >= 'a' && r <= 'z' do return r - 32
	if r >= 'A' && r <= 'Z' do return r + 32
	return r
}
