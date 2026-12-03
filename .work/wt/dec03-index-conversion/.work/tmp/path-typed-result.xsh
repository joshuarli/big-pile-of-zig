pure path_of(value: Str) -> Result[Path, Str] { value as Path }
let result = path_of("a\0b")
assert result is Err(_)
print "caught"
