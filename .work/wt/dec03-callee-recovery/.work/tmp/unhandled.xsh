proc parsed(value: Str) [error] -> Int { value.parse_int()? }
let failure = parsed("bad")
print $failure
