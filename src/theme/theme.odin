// Package theme loads color themes for ve. A theme file is a palette (any
// names you like: background, color0..15, ink1, ...) plus an optional `roles`
// section that assigns palette entries or hex colors to parts of the editor.
// Roles that are not assigned get sensible defaults from the palette.
package theme

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"

Color :: distinct u32 // 0xRRGGBB
NONE :: Color(0xff000000) // use the terminal's default color

// Every colored thing in the editor. Names in theme files are matched
// ignoring case, '_' and '-', so line_number, line-number and LineNumber work.
Role :: enum u8 {
	Background,
	Foreground,
	Cursor,
	Panel, // status bar background
	Panel_Text,
	Current_Line,
	Selection,
	Border, // `~` filler lines, inactive things
	Line_Number,
	Line_Number_Current,
	Comment,
	Keyword,
	Type,
	String,
	Number,
	Constant,
	Function,
	Operator,
	Search,
	Error,
	Warning,
	Message,
	Mode_Normal,
	Mode_Insert,
	Mode_Visual,
	Mode_Command,
	Mode_Text, // text drawn on top of the mode badge
}

// Which palette entry each role uses when the file does not say.
@(rodata)
DEFAULT_SOURCE := [Role]string {
	.Background          = "background",
	.Foreground          = "foreground",
	.Cursor              = "cursor",
	.Panel               = "ink1",
	.Panel_Text          = "foreground",
	.Current_Line        = "ink2",
	.Selection           = "ink2",
	.Border              = "ink3",
	.Line_Number         = "comment",
	.Line_Number_Current = "color8",
	.Comment             = "comment",
	.Keyword             = "color13",
	.Type                = "color11",
	.String              = "color10",
	.Number              = "color9",
	.Constant            = "color9",
	.Function            = "color12",
	.Operator            = "color8",
	.Search              = "color3",
	.Error               = "color5",
	.Warning             = "color3",
	.Message             = "foreground",
	.Mode_Normal         = "color4",
	.Mode_Insert         = "color10",
	.Mode_Visual         = "color13",
	.Mode_Command        = "color3",
	.Mode_Text           = "background",
}

// Section names that hold role assignments instead of palette colors.
ROLE_SECTIONS :: []string{"roles", "highlights", "ui", "editor"}

Theme :: struct {
	colors: [Role]Color,
}

// The built-in theme, compiled into the binary.
DEFAULT_SOURCE_TEXT :: #load("../../themes/moo.yml", string)

default_theme :: proc() -> Theme {
	t, warn := from_source(DEFAULT_SOURCE_TEXT, "default.yml")
	assert(warn == "", warn)
	return t
}

// load reads a theme file. On a fatal error ok is false and the returned theme
// should be ignored; msg may also carry a non-fatal warning when ok is true.
load :: proc(path: string) -> (t: Theme, msg: string, ok: bool) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return {}, fmt.tprintf("theme: cannot read %s: %v", path, err), false
	}
	t, msg = from_source(string(data), path)
	if strings.has_prefix(msg, "fatal: ") {
		return {}, msg[7:], false
	}
	return t, msg, true
}

// from_source parses `src`, choosing the format from the file name.
from_source :: proc(src: string, name: string) -> (t: Theme, msg: string) {
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		return default_theme_fallback(), "fatal: out of memory"
	}
	defer virtual.arena_destroy(&arena)

	root: ^Table
	perr: string
	{
		context.allocator = virtual.arena_allocator(&arena)
		switch detect_format(src, name) {
		case .Json:   root, perr = parse_json(src)
		case .Yaml:   root, perr = parse_yaml(src)
		case .Scheme: root, perr = parse_scheme(src)
		}
		if perr != "" {
			return {}, fmt.tprintf("fatal: %s: %s", name, perr)
		}
		t, msg = build(root)
	}
	if msg != "" do msg = fmt.tprintf("%s: %s", name, msg)
	return
}

Format :: enum {
	Json,
	Yaml,
	Scheme,
}

detect_format :: proc(src, name: string) -> Format {
	lower := strings.to_lower(name, context.temp_allocator)
	switch {
	case strings.has_suffix(lower, ".json"), strings.has_suffix(lower, ".json5"):
		return .Json
	case strings.has_suffix(lower, ".yml"), strings.has_suffix(lower, ".yaml"):
		return .Yaml
	case strings.has_suffix(lower, ".scm"), strings.has_suffix(lower, ".ss"),
	     strings.has_suffix(lower, ".sld"), strings.has_suffix(lower, ".lisp"),
	     strings.has_suffix(lower, ".el"):
		return .Scheme
	}
	s := strings.trim_left_space(src)
	if strings.has_prefix(s, "{") do return .Json
	if strings.has_prefix(s, "(") || strings.has_prefix(s, ";") do return .Scheme
	return .Yaml
}

// build turns a parsed tree into a Theme.
@(private)
build :: proc(root: ^Table) -> (t: Theme, warning: string) {
	palette := make(map[string]Color)
	roles: [dynamic]^Table
	collect(root, &palette, &roles)
	fill_palette_gaps(&palette)

	for role in Role {
		t.colors[role] = palette[DEFAULT_SOURCE[role]] or_else NONE
	}

	for section in roles {
		for key, v in section.entries {
			value, is_text := v.(string)
			if !is_text do continue
			role, found := role_from_name(key)
			if !found {
				if warning == "" do warning = fmt.tprintf("unknown role '%s'", key)
				continue
			}
			c, resolved := resolve(value, palette)
			if !resolved {
				if warning == "" do warning = fmt.tprintf("role '%s': unknown color '%s'", key, value)
				continue
			}
			t.colors[role] = c
		}
	}
	return
}

// collect gathers every hex color in the tree (at any depth) into the palette
// and remembers the role sections.
@(private)
collect :: proc(t: ^Table, palette: ^map[string]Color, roles: ^[dynamic]^Table) {
	for key, v in t.entries {
		switch x in v {
		case string:
			if c, ok := parse_hex(x); ok do palette[key] = c
		case ^Table:
			is_roles := false
			for name in ROLE_SECTIONS do if strings.equal_fold(key, name) do is_roles = true
			if is_roles {
				append(roles, x)
			} else {
				collect(x, palette, roles)
			}
		}
	}
}

// fill_palette_gaps derives the standard names from whatever a file provides,
// so a plain 16-color terminal palette is already a complete theme.
@(private)
fill_palette_gaps :: proc(p: ^map[string]Color) {
	get :: proc(p: ^map[string]Color, names: ..string) -> (Color, bool) {
		for n in names do if c, ok := p[n]; ok do return c, true
		return NONE, false
	}
	if _, ok := p["background"]; !ok do p["background"] = get(p, "color0", "bg") or_else Color(0x1c1c1c)
	if _, ok := p["foreground"]; !ok do p["foreground"] = get(p, "color7", "color15", "fg") or_else Color(0xd0d0d0)
	bg, fg := p["background"], p["foreground"]
	if _, ok := p["cursor"]; !ok do p["cursor"] = fg

	for i in 0 ..< 16 {
		name := fmt.tprintf("color%d", i)
		if _, ok := p[name]; ok do continue
		if i >= 8 {
			if c, found := p[fmt.tprintf("color%d", i - 8)]; found {
				p[name] = c
				continue
			}
		}
		p[name] = i == 0 ? bg : mix(bg, fg, 0.55 + f32(i % 8) * 0.05)
	}
	if _, ok := p["ink1"]; !ok do p["ink1"] = mix(bg, fg, 0.05)
	if _, ok := p["ink2"]; !ok do p["ink2"] = mix(bg, fg, 0.10)
	if _, ok := p["ink3"]; !ok do p["ink3"] = mix(bg, fg, 0.17)
	if _, ok := p["comment"]; !ok do p["comment"] = mix(bg, fg, 0.30)
}

@(private)
resolve :: proc(value: string, palette: map[string]Color) -> (Color, bool) {
	if c, ok := parse_hex(value); ok do return c, true
	if strings.equal_fold(value, "none") || strings.equal_fold(value, "default") do return NONE, true
	if c, ok := palette[value]; ok do return c, true
	return NONE, false
}

@(private)
role_from_name :: proc(name: string) -> (Role, bool) {
	want := normalize(name)
	for r in Role {
		if normalize(fmt.tprint(r)) == want do return r, true
	}
	return .Background, false
}

@(private)
normalize :: proc(s: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	for ch in s {
		if ch == '_' || ch == '-' || ch == ' ' do continue
		strings.write_rune(&b, ch >= 'A' && ch <= 'Z' ? ch + 32 : ch)
	}
	return strings.to_string(b)
}

// parse_hex accepts #rgb, #rrggbb and #rrggbbaa (alpha is ignored).
parse_hex :: proc(s: string) -> (Color, bool) {
	str := strings.trim_space(s)
	if len(str) < 4 || str[0] != '#' do return NONE, false
	h := str[1:]
	for i in 0 ..< len(h) do if !is_hex_digit(h[i]) do return NONE, false
	v: u32
	switch len(h) {
	case 3:
		for i in 0 ..< 3 {
			d := hex_val(h[i])
			v = v << 8 | (d << 4 | d)
		}
	case 6, 8:
		for i in 0 ..< 6 do v = v << 4 | hex_val(h[i])
	case:
		return NONE, false
	}
	return Color(v), true
}

is_hex_digit :: proc(c: u8) -> bool {
	return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

@(private)
hex_val :: proc(c: u8) -> u32 {
	switch c {
	case '0' ..= '9': return u32(c - '0')
	case 'a' ..= 'f': return u32(c - 'a' + 10)
	case 'A' ..= 'F': return u32(c - 'A' + 10)
	}
	return 0
}

// mix blends a toward b by t (0 = a, 1 = b).
mix :: proc(a, b: Color, t: f32) -> Color {
	ch :: proc(a, b: Color, shift: u32, t: f32) -> u32 {
		x := f32((u32(a) >> shift) & 0xff)
		y := f32((u32(b) >> shift) & 0xff)
		return u32(x + (y - x) * t + 0.5) & 0xff
	}
	return Color(ch(a, b, 16, t) << 16 | ch(a, b, 8, t) << 8 | ch(a, b, 0, t))
}

@(private)
default_theme_fallback :: proc() -> Theme {
	t: Theme
	for &c in t.colors do c = NONE
	return t
}
