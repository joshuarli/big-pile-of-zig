type Row = {label: Str}
proc read() [error] -> Result[Row] { fail "not ready" }
let selected = read()?.label
print $selected
