type GroundScale = pure(value: Int) -> Int
type GroundScaleState = {operation: GroundScale, label: Str}
pure first(value: Int) -> Int { value + 1 }
pure second(value: Int) -> Int { value + 2 }
var state: GroundScaleState = {operation: first, label: "initial"}
pure read_scale(value: Int) -> Int { state.operation(value) }
proc replace_operation() [] -> Unit {
  state.operation = second
  state.label = "field"
}
let before = read_scale(40)
replace_operation()
let after_field_write = read_scale(40)
let field_label = state.label
state = {operation: first, label: "whole"}
let after_whole_write = read_scale(40)
let whole_label = state.label
print f"{before} {after_field_write} {field_label} {after_whole_write} {whole_label}"
