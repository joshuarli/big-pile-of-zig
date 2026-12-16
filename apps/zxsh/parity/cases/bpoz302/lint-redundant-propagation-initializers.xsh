let inside = (run.text printf inside ?)
let outside = (run.text printf outside)?
var raw = (run.bytes printf first)?
raw = (run.bytes printf second ?)
print $inside $outside ${raw.len()}
