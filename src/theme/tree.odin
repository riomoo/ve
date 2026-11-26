package theme

// Every theme format (JSON, YAML, Scheme) is parsed into this one small tree,
// so the code that turns a palette into editor colors exists exactly once.
// A leaf is a string; a branch is a table of named children.

Value :: union {
	string,
	^Table,
}

Table :: struct {
	entries: map[string]Value,
}

new_table :: proc() -> ^Table {
	t := new(Table)
	t.entries = make(map[string]Value)
	return t
}

table_set :: proc(t: ^Table, key: string, v: Value) {
	t.entries[key] = v
}
