let inside = (run.text printf inside ?)
var raw = (run.bytes printf first)?
raw = (run.bytes printf second ?)
print $inside ${raw.len()}
