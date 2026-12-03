proc path_of(value: Str) [error] -> Result[Path, Str] { Ok(value as Path) }
let result = path_of("a\0b")
assert result is Err(_)
print "caught"
