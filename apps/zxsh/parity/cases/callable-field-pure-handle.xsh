type Holder = {handle: Pure, ignored: Any}
pure first() -> Int { 11 }
pure second() -> Int { 22 }
var holder: Holder = {handle: first, ignored: "start"}
proc replace_fields() [] -> Unit {
  holder.handle = second
  holder.ignored = "field"
}
pure read_handle() -> Any { holder.handle.call() }
proc read_ignored() [error] -> Result[Str] {
  holder.ignored.require(Str)?
}
let before = read_handle().require(Int)?
replace_fields()
let after_field_write = read_handle().require(Int)?
let field_data = read_ignored()?
holder = {handle: first, ignored: "whole"}
let after_whole_write = read_handle().require(Int)?
let whole_data = read_ignored()?
print f"{before} {after_field_write} {field_data} {after_whole_write} {whole_data}"
