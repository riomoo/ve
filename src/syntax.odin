package ve

import "core:strings"

// A small table-driven highlighter. Each language is a list of words plus its
// comment and string syntax. Adding a language means adding one Lang entry.

Hl :: enum u8 {
	Normal,
	Comment,
	Keyword,
	Type,
	String,
	Number,
	Constant,
	Function,
	Operator,
}

Lang :: struct {
	name:          string,
	exts:          []string,
	line_comment:  string,
	line_comment2: string,
	block_open:    string,
	block_close:   string,
	quotes:        string, // characters that start a string
	raw_quote:     u8, // a quote with no escapes (Odin/Go backticks)
	keywords:      []string,
	types:         []string,
	constants:     []string,
	lisp:          bool, // identifiers may contain - ? ! * < > = / +
	key_colon:     bool, // `key:` at line start is a key (YAML/TOML)
	preproc:       bool, // `#include` style directives (C)
}

@(rodata)
LANGS := [?]Lang {
	{
		name = "odin", exts = {".odin"},
		line_comment = "//", block_open = "/*", block_close = "*/",
		quotes = "\"'`", raw_quote = '`',
		keywords = {"package", "import", "foreign", "proc", "struct", "enum", "union", "bit_set", "bit_field", "map",
			"dynamic", "distinct", "using", "if", "else", "when", "for", "in", "not_in", "switch", "case", "break",
			"continue", "fallthrough", "defer", "return", "do", "or_else", "or_return", "or_break", "or_continue",
			"cast", "transmute", "auto_cast", "context", "where", "matrix", "typeid", "asm", "size_of", "align_of",
			"offset_of", "type_of", "len", "cap", "make", "new", "delete", "free", "append"},
		types = {"int", "uint", "i8", "i16", "i32", "i64", "i128", "u8", "u16", "u32", "u64", "u128", "uintptr",
			"f16", "f32", "f64", "complex64", "complex128", "quaternion256", "bool", "b8", "b16", "b32", "b64",
			"string", "cstring", "rune", "rawptr", "any", "byte"},
		constants = {"true", "false", "nil"},
	},
	{
		name = "zig", exts = {".zig", ".zon"},
		line_comment = "//", quotes = "\"'",
		keywords = {"const", "var", "fn", "pub", "struct", "enum", "union", "error", "if", "else", "while", "for",
			"switch", "return", "break", "continue", "defer", "errdefer", "try", "catch", "orelse", "and", "or",
			"comptime", "inline", "export", "extern", "test", "usingnamespace", "async", "await", "suspend",
			"resume", "nosuspend", "threadlocal", "packed", "opaque", "align", "allowzero", "noalias", "volatile",
			"linksection", "callconv", "unreachable", "anytype", "anyframe"},
		types = {"i8", "u8", "i16", "u16", "i32", "u32", "i64", "u64", "i128", "u128", "isize", "usize", "f16",
			"f32", "f64", "f80", "f128", "bool", "void", "noreturn", "type", "anyerror", "comptime_int",
			"comptime_float", "c_int", "c_uint", "c_long", "c_ulong", "c_char", "anyopaque"},
		constants = {"true", "false", "null", "undefined"},
	},
	{
		name = "c", exts = {".c", ".h", ".cc", ".cpp", ".cxx", ".hpp", ".hh", ".m"},
		line_comment = "//", block_open = "/*", block_close = "*/", quotes = "\"'", preproc = true,
		keywords = {"auto", "break", "case", "const", "continue", "default", "do", "else", "enum", "extern", "for",
			"goto", "if", "inline", "register", "restrict", "return", "sizeof", "static", "struct", "switch",
			"typedef", "union", "volatile", "while", "class", "namespace", "template", "typename", "public",
			"private", "protected", "virtual", "override", "new", "delete", "this", "try", "catch", "throw",
			"using", "constexpr", "noexcept", "static_assert", "operator", "friend", "explicit", "mutable"},
		types = {"int", "char", "float", "double", "void", "long", "short", "unsigned", "signed", "bool", "size_t",
			"ssize_t", "ptrdiff_t", "uint8_t", "uint16_t", "uint32_t", "uint64_t", "int8_t", "int16_t", "int32_t",
			"int64_t", "uintptr_t", "intptr_t", "wchar_t", "FILE"},
		constants = {"true", "false", "NULL", "nullptr"},
	},
	{
		name = "go", exts = {".go"},
		line_comment = "//", block_open = "/*", block_close = "*/", quotes = "\"'`", raw_quote = '`',
		keywords = {"break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough", "for",
			"func", "go", "goto", "if", "import", "interface", "map", "package", "range", "return", "select",
			"struct", "switch", "type", "var"},
		types = {"int", "int8", "int16", "int32", "int64", "uint", "uint8", "uint16", "uint32", "uint64", "uintptr",
			"float32", "float64", "complex64", "complex128", "string", "bool", "byte", "rune", "error", "any"},
		constants = {"true", "false", "nil", "iota"},
	},
	{
		name = "rust", exts = {".rs"},
		line_comment = "//", block_open = "/*", block_close = "*/", quotes = "\"",
		keywords = {"as", "break", "const", "continue", "crate", "else", "enum", "extern", "fn", "for", "if", "impl",
			"in", "let", "loop", "match", "mod", "move", "mut", "pub", "ref", "return", "self", "Self", "static",
			"struct", "super", "trait", "type", "unsafe", "use", "where", "while", "async", "await", "dyn"},
		types = {"i8", "i16", "i32", "i64", "i128", "isize", "u8", "u16", "u32", "u64", "u128", "usize", "f32", "f64",
			"bool", "char", "str", "String", "Vec", "Option", "Result", "Box"},
		constants = {"true", "false", "None", "Some", "Ok", "Err"},
	},
	{
		name = "python", exts = {".py", ".pyw"},
		line_comment = "#", quotes = "\"'",
		keywords = {"def", "class", "if", "elif", "else", "for", "while", "return", "import", "from", "as", "with",
			"try", "except", "finally", "raise", "pass", "break", "continue", "lambda", "yield", "global",
			"nonlocal", "assert", "del", "in", "is", "not", "and", "or", "async", "await", "match", "case"},
		types = {"int", "float", "str", "bool", "list", "dict", "set", "tuple", "bytes", "object"},
		constants = {"True", "False", "None"},
	},
	{
		name = "javascript", exts = {".js", ".mjs", ".cjs", ".ts", ".tsx", ".jsx"},
		line_comment = "//", block_open = "/*", block_close = "*/", quotes = "\"'`",
		keywords = {"break", "case", "catch", "class", "const", "continue", "debugger", "default", "delete", "do",
			"else", "export", "extends", "finally", "for", "function", "if", "import", "in", "instanceof", "let",
			"new", "return", "super", "switch", "this", "throw", "try", "typeof", "var", "void", "while", "with",
			"yield", "async", "await", "of", "interface", "type", "enum", "implements", "from"},
		types = {"string", "number", "boolean", "any", "unknown", "never", "object"},
		constants = {"true", "false", "null", "undefined", "NaN", "Infinity"},
	},
	{
		name = "lua", exts = {".lua"},
		line_comment = "--", block_open = "--[[", block_close = "]]", quotes = "\"'",
		keywords = {"and", "break", "do", "else", "elseif", "end", "for", "function", "goto", "if", "in", "local",
			"not", "or", "repeat", "return", "then", "until", "while"},
		constants = {"true", "false", "nil"},
	},
	{
		name = "scheme", exts = {".scm", ".ss", ".sld", ".rkt", ".lisp", ".el", ".clj", ".fnl"},
		line_comment = ";", block_open = "#|", block_close = "|#", quotes = "\"", lisp = true,
		keywords = {"define", "lambda", "let", "let*", "letrec", "if", "cond", "case", "and", "or", "when", "unless",
			"begin", "do", "set!", "quote", "quasiquote", "define-syntax", "syntax-rules", "define-module",
			"use-modules", "define-record-type", "define-public", "else", "defun", "defvar", "defmacro"},
		constants = {"#t", "#f", "#true", "#false", "nil", "t"},
	},
	{
		name = "shell", exts = {".sh", ".bash", ".zsh", ".fish"},
		line_comment = "#", quotes = "\"'",
		keywords = {"if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac",
			"function", "return", "in", "local", "export", "readonly", "source", "exit", "break", "continue"},
		constants = {"true", "false"},
	},
	{
		name = "json", exts = {".json", ".json5"},
		line_comment = "//", quotes = "\"",
		constants = {"true", "false", "null"},
	},
	{
		name = "yaml", exts = {".yml", ".yaml", ".toml", ".ini", ".conf"},
		line_comment = "#", quotes = "\"'", key_colon = true,
		constants = {"true", "false", "null", "yes", "no", "on", "off"},
	},
}

Syntax_State :: struct {
	lang:      ^Lang,
	lang_path: string, // path the language was detected for
	version:   int, // buffer version the block states were computed for
	in_block:  [dynamic]bool, // is line i inside a block comment at its start
}

// syntax_reset forces language detection on the next frame (after :e or :w name).
syntax_reset :: proc(s: ^Syntax_State) {
	delete(s.lang_path)
	s.lang_path = ""
	s.lang = nil
	s.version = 0
}

syntax_destroy :: proc(s: ^Syntax_State) {
	delete(s.in_block)
	delete(s.lang_path)
}

detect_lang :: proc(path: string, first_line: string) -> ^Lang {
	lower := strings.to_lower(path, context.temp_allocator)
	for &l in LANGS {
		for ext in l.exts do if strings.has_suffix(lower, ext) do return &l
	}
	if strings.has_prefix(first_line, "#!") {
		switch {
		case strings.contains(first_line, "python"): return lang_named("python")
		case strings.contains(first_line, "guile"), strings.contains(first_line, "scheme"): return lang_named("scheme")
		case strings.contains(first_line, "sh"): return lang_named("shell")
		}
	}
	return nil
}

lang_named :: proc(name: string) -> ^Lang {
	for &l in LANGS do if l.name == name do return &l
	return nil
}

// syntax_prepare re-detects the language and recomputes block-comment state
// when the buffer has changed since the last frame.
syntax_prepare :: proc(e: ^Editor) {
	s := &e.syntax
	b := &e.buf
	if s.lang_path != b.path || (s.lang == nil && s.version == 0) {
		delete(s.lang_path)
		s.lang_path = strings.clone(b.path)
		s.lang = detect_lang(b.path, line_text(b, 0))
		s.version = -1
	}
	if s.version == b.version do return
	s.version = b.version
	resize(&s.in_block, line_count(b) + 1)
	if s.lang == nil || s.lang.block_open == "" {
		for &v in s.in_block do v = false
		return
	}
	scratch := make([dynamic]Hl, context.temp_allocator)
	state := false
	for li in 0 ..< line_count(b) {
		s.in_block[li] = state
		line := line_text(b, li)
		resize(&scratch, len(line))
		state = highlight_line(s.lang, line, state, scratch[:])
	}
	s.in_block[line_count(b)] = state
}

// highlight_line fills `out` (one entry per byte) and returns whether a block
// comment is still open at the end of the line.
highlight_line :: proc(lang: ^Lang, line: string, in_block: bool, out: []Hl) -> bool {
	for &h in out do h = .Normal
	i := 0
	if in_block {
		close := strings.index(line, lang.block_close)
		if close < 0 {
			for &h in out do h = .Comment
			return true
		}
		for j in 0 ..< close + len(lang.block_close) do out[j] = .Comment
		i = close + len(lang.block_close)
	}

	mark :: proc(out: []Hl, from, to: int, h: Hl) {
		for j in from ..< min(to, len(out)) do out[j] = h
	}

	at_line_start := true
	for i < len(line) {
		c := line[i]
		rest := line[i:]
		if c == ' ' || c == '\t' {
			i += 1
			continue
		}

		if lang.line_comment != "" && strings.has_prefix(rest, lang.line_comment) && !(lang.block_open != "" && strings.has_prefix(rest, lang.block_open)) {
			mark(out, i, len(line), .Comment)
			return false
		}
		if lang.line_comment2 != "" && strings.has_prefix(rest, lang.line_comment2) {
			mark(out, i, len(line), .Comment)
			return false
		}
		if lang.block_open != "" && strings.has_prefix(rest, lang.block_open) {
			close := strings.index(line[i + len(lang.block_open):], lang.block_close)
			if close < 0 {
				mark(out, i, len(line), .Comment)
				return true
			}
			end := i + len(lang.block_open) + close + len(lang.block_close)
			mark(out, i, end, .Comment)
			i = end
			continue
		}
		if strings.index_byte(lang.quotes, c) >= 0 && !(lang.lisp && c == '\'') {
			j := i + 1
			raw := c == lang.raw_quote
			for j < len(line) && line[j] != c {
				if !raw && line[j] == '\\' do j += 1
				j += 1
			}
			j = min(j + 1, len(line))
			mark(out, i, j, .String)
			i = j
			at_line_start = false
			continue
		}
		if lang.preproc && c == '#' && at_line_start {
			j := i + 1
			for j < len(line) && is_ident_byte(line[j], false) do j += 1
			mark(out, i, j, .Keyword)
			i = j
			at_line_start = false
			continue
		}
		if c >= '0' && c <= '9' {
			j := i
			for j < len(line) && (is_ident_byte(line[j], false) || line[j] == '.') do j += 1
			mark(out, i, j, .Number)
			i = j
			at_line_start = false
			continue
		}
		if is_ident_start(c, lang.lisp) {
			j := i
			for j < len(line) && is_ident_byte(line[j], lang.lisp) do j += 1
			word := line[i:j]
			h := classify(lang, line, i, j, word, at_line_start)
			mark(out, i, j, h)
			i = j
			at_line_start = false
			continue
		}
		if !lang.lisp && strings.index_byte("+-*/%=<>!&|^~?:", c) >= 0 {
			out[i] = .Operator
		}
		at_line_start = false
		i += 1
	}
	return false
}

@(private = "file")
classify :: proc(lang: ^Lang, line: string, start, end: int, word: string, at_line_start: bool) -> Hl {
	for k in lang.keywords do if k == word do return .Keyword
	for t in lang.types do if t == word do return .Type
	for c in lang.constants do if c == word do return .Constant

	next := end
	for next < len(line) && line[next] == ' ' do next += 1
	if lang.key_colon && at_line_start && next < len(line) && line[next] == ':' do return .Keyword
	if lang.lisp {
		prev := start - 1
		for prev >= 0 && line[prev] == ' ' do prev -= 1
		if prev >= 0 && line[prev] == '(' do return .Function
		return .Normal
	}
	if next < len(line) && line[next] == '(' do return .Function

	// conventions: ALL_CAPS constants, Capitalized types
	upper, lower := 0, 0
	for ch in word {
		if ch >= 'A' && ch <= 'Z' do upper += 1
		if ch >= 'a' && ch <= 'z' do lower += 1
	}
	if upper > 0 && lower == 0 && len(word) > 1 do return .Constant
	if word[0] >= 'A' && word[0] <= 'Z' && lower > 0 do return .Type
	return .Normal
}

@(private = "file")
is_ident_start :: proc(c: u8, lisp: bool) -> bool {
	if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c >= 0x80 do return true
	return lisp && strings.index_byte("#-?!*<>=/+:&%$~^.", c) >= 0
}

@(private = "file")
is_ident_byte :: proc(c: u8, lisp: bool) -> bool {
	if is_ident_start(c, lisp) || (c >= '0' && c <= '9') do return true
	return false
}
