proc parsed(value: Str) [error] -> Int { value.parse_int()? }
let failure: Result[Int] = try { parsed("bad") }
failure?
