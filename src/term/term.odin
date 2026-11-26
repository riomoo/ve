// Package term is ve's terminal layer: raw mode, window size, key input and a
// double-buffered cell grid that is diffed and flushed in a single write.
// It knows nothing about editing; the editor draws cells and calls present().
package term

import "core:c"
import "core:sys/posix"

foreign import libc "system:c"

@(default_calling_convention = "c")
foreign libc {
	ioctl :: proc(fd: c.int, request: c.ulong, #c_vararg args: ..any) -> c.int ---
}

when ODIN_OS == .Linux {
	TIOCGWINSZ :: c.ulong(0x5413)
} else {
	TIOCGWINSZ :: c.ulong(0x40087468) // Darwin and the BSDs
}

@(private)
Winsize :: struct {
	rows, cols, xpixel, ypixel: u16,
}

@(private)
saved_termios: posix.termios

@(private)
raw_enabled: bool

STDIN :: posix.FD(0)
STDOUT :: posix.FD(1)

// enter puts the terminal in raw mode and switches to the alternate screen.
enter :: proc() -> bool {
	if posix.tcgetattr(STDIN, &saved_termios) != .OK {
		return false
	}
	raw := saved_termios
	raw.c_iflag -= {.BRKINT, .ICRNL, .INPCK, .ISTRIP, .IXON}
	raw.c_oflag -= {.OPOST}
	raw.c_cflag += {.CS8}
	raw.c_lflag -= {.ECHO, .ICANON, .IEXTEN, .ISIG}
	raw.c_cc[.VMIN] = 0
	raw.c_cc[.VTIME] = 0
	if posix.tcsetattr(STDIN, .TCSAFLUSH, &raw) != .OK {
		return false
	}
	raw_enabled = true
	// alternate screen, clear, cursor home
	write_string("\x1b[?1049h\x1b[2J\x1b[H")
	return true
}

// leave restores the terminal exactly as it was before enter().
// It is safe to call more than once.
leave :: proc() {
	if !raw_enabled do return
	// default colors, show cursor, default cursor shape, main screen
	write_string("\x1b[0m\x1b[?25h\x1b[0 q\x1b[?1049l")
	posix.tcsetattr(STDIN, .TCSAFLUSH, &saved_termios)
	raw_enabled = false
}

// size returns the terminal size in cells, falling back to 80x24.
size :: proc() -> (cols, rows: int) {
	ws: Winsize
	if ioctl(c.int(STDOUT), TIOCGWINSZ, &ws) == -1 || ws.cols == 0 {
		return 80, 24
	}
	return int(ws.cols), int(ws.rows)
}

write_bytes :: proc(data: []u8) {
	rest := data
	for len(rest) > 0 {
		n := posix.write(STDOUT, raw_data(rest), c.size_t(len(rest)))
		if n <= 0 {
			if posix.errno() == .EINTR || posix.errno() == .EAGAIN do continue
			return
		}
		rest = rest[n:]
	}
}

write_string :: proc(s: string) {
	write_bytes(transmute([]u8)s)
}
