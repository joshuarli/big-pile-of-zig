pure parse(perms: Str, enabled: Bool) -> Str {
  var result = ""
  for p in perms {
    match p {
      "a" => result = f"{result}a"
      "x" => if enabled { result = f"{result}x" }, else => return f"bad {p}"
    }
  }
  result
}
assert parse("ax", true) == "ax"
assert parse("ax", false) == "a"
assert parse("az", true) == "bad z"
var count = 0
match 1 { 1 => if false { count = 1 } else { count = 2 }, else => count = 3 }
assert count == 2
let item: Int? = 4
match 2 { 1 => if let n = item { count = n }, else => count = 5 }
assert count == 5
match 1 { 1 => if let 5 = count { count = 6 }, else => count = 7 }
assert count == 6
