proc path_of(value: Str) [io, error] -> Result[Path] {
  defer { print "cleanup" }
  value as Path
}
let result = path_of("a\0b")
assert result is Err(_)
print "caught"
