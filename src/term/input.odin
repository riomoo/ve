package term

import "core:c"
import "core:sys/posix"
import "core:unicode/utf8"

Key_Kind :: enum u8 {
	None,
	Char, // printable rune, or a control/alt chord when the flags are set
	Enter,
	Tab,
	Backspace,
	Escape,
	Up,
	Down,
	Left,
	Right,
	Home,
	End,
	Page_Up,
	Page_Down,
	Insert,
	Delete,
}

Key :: struct {
	kind: Key_Kind,
	r:    rune, // for .Char: the rune ('a' for both `a` and Ctrl-A)
	ctrl: bool,
	alt:  bool,
}

// How long to wait after a lone ESC before deciding it is the Escape key
// rather than the start of an escape sequence.
ESC_TIMEOUT_MS :: 25

@(private)
Reader :: struct {
	buf:   [512]u8,
	start: int,
	end:   int,
}

@(private)
rd: Reader

@(private)
avail :: proc() -> int {return rd.end - rd.start}

@(private)
peek :: proc(i: int) -> u8 {return rd.buf[rd.start + i]}

@(private)
consume :: proc(n: int) {
	rd.start += n
	if rd.start >= rd.end {
		rd.start, rd.end = 0, 0
	}
}

// fill waits up to timeout_ms for input and appends whatever is available.
// timeout_ms < 0 waits forever.
@(private)
fill :: proc(timeout_ms: int) -> bool {
	if rd.start > 0 && rd.end == len(rd.buf) {
		copy(rd.buf[:], rd.buf[rd.start:rd.end])
		rd.end -= rd.start
		rd.start = 0
	}
	if rd.end == len(rd.buf) do return true

	pfd := posix.pollfd {
		fd     = STDIN,
		events = {.IN},
	}
	if posix.poll(&pfd, 1, c.int(timeout_ms)) <= 0 do return false

	n := posix.read(STDIN, &rd.buf[rd.end], c.size_t(len(rd.buf) - rd.end))
	if n <= 0 do return false
	rd.end += int(n)
	return true
}

// read_key returns the next key, waiting up to timeout_ms (-1 = forever).
// ok is false when the timeout expired with no input.
read_key :: proc(timeout_ms: int) -> (key: Key, ok: bool) {
	if avail() == 0 && !fill(timeout_ms) {
		return {}, false
	}
	b := peek(0)

	if b == 0x1b do return read_escape(), true
	if b >= 0x80 || (b >= 0x20 && b != 127) do return read_utf8(), true

	consume(1)
	switch b {
	case '\r':      key = {kind = .Enter}
	case '\t':      key = {kind = .Tab}
	case 127, 8:    key = {kind = .Backspace}
	case 0:         key = {kind = .Char, r = ' ', ctrl = true}
	case 28 ..= 31: key = {kind = .Char, r = rune('\\' + b - 28), ctrl = true}
	case:           key = {kind = .Char, r = rune('a' + b - 1), ctrl = true}
	}
	return key, true
}

@(private)
read_utf8 :: proc() -> Key {
	need := 1
	b := peek(0)
	switch {
	case b >= 0xf0: need = 4
	case b >= 0xe0: need = 3
	case b >= 0xc0: need = 2
	}
	for avail() < need {
		if !fill(ESC_TIMEOUT_MS) do break
	}
	if avail() < need {
		consume(avail())
		return {kind = .Char, r = utf8.RUNE_ERROR}
	}
	r, size := utf8.decode_rune(rd.buf[rd.start:rd.start + need])
	consume(max(size, 1))
	return {kind = .Char, r = r}
}

@(private)
read_escape :: proc() -> Key {
	if avail() < 2 do fill(ESC_TIMEOUT_MS)
	if avail() < 2 {
		consume(1)
		return {kind = .Escape}
	}

	switch peek(1) {
	case '[':
		return read_csi()
	case 'O':
		if avail() < 3 do fill(ESC_TIMEOUT_MS)
		if avail() < 3 {
			consume(2)
			return {kind = .Char, r = 'O', alt = true}
		}
		f := peek(2)
		consume(3)
		return key_for_final(f, 0)
	case 0x1b:
		consume(1)
		return {kind = .Escape}
	}

	// Alt + key: decode the following key and flag it.
	consume(1)
	k, _ := read_key(0)
	k.alt = true
	return k
}

@(private)
read_csi :: proc() -> Key {
	// ESC [ params... final(0x40..0x7e)
	i := 2
	for {
		for i >= avail() {
			if !fill(ESC_TIMEOUT_MS) {
				consume(avail())
				return {}
			}
		}
		ch := peek(i)
		if ch >= 0x40 && ch <= 0x7e do break
		i += 1
	}
	final := peek(i)
	param := 0
	for j in 2 ..< i {
		ch := peek(j)
		if ch == ';' do break // ignore modifier parameters
		if ch >= '0' && ch <= '9' do param = param * 10 + int(ch - '0')
	}
	consume(i + 1)
	return key_for_final(final, param)
}

@(private)
key_for_final :: proc(final: u8, param: int) -> Key {
	switch final {
	case 'A': return {kind = .Up}
	case 'B': return {kind = .Down}
	case 'C': return {kind = .Right}
	case 'D': return {kind = .Left}
	case 'H': return {kind = .Home}
	case 'F': return {kind = .End}
	case '~':
		switch param {
		case 1, 7: return {kind = .Home}
		case 4, 8: return {kind = .End}
		case 2: return {kind = .Insert}
		case 3: return {kind = .Delete}
		case 5: return {kind = .Page_Up}
		case 6: return {kind = .Page_Down}
		}
	}
	return {}
}
