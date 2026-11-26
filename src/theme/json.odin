package theme

import "core:encoding/json"
import "core:fmt"

// parse_json reads JSON (JSON5 extras such as comments and trailing commas
// are accepted) into a Table. Arrays and nulls are ignored.
parse_json :: proc(src: string) -> (root: ^Table, err: string) {
	v, jerr := json.parse_string(src, .JSON5)
	if jerr != .None {
		return nil, fmt.tprintf("json: %v", jerr)
	}
	obj, ok := v.(json.Object)
	if !ok {
		return nil, "json: top level must be an object"
	}
	return json_table(obj), ""
}

@(private = "file")
json_table :: proc(obj: json.Object) -> ^Table {
	t := new_table()
	for k, v in obj {
		switch x in v {
		case json.Object:  table_set(t, k, json_table(x))
		case json.String:  table_set(t, k, string(x))
		case json.Integer: table_set(t, k, fmt.aprint(x))
		case json.Float:   table_set(t, k, fmt.aprint(x))
		case json.Boolean: table_set(t, k, x ? "true" : "false")
		case json.Null, json.Array:
		}
	}
	return t
}
