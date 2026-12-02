pure pick(value) { value ?? 42 }
pure read(text: Str) -> Int { pick(text.parse_int()) }
let good: Result[Int] = " -7 ".parse_int()
let bad: Result[Int] = "no".parse_int()
assert (good ?? 0) == -7
assert read("0x10") == 16
assert read("invalid") == 42
if let Err(problem) = bad { print ${problem.message} }
print ${bad ?? 42}
