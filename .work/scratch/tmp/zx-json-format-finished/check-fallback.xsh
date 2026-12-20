proc bad() -> Result[Int] { let v = 42 ?? { fail f"bad: {.message}" }; Ok(v) }
proc f() -> Int { let xs = [1]; xs[0]? }
print ${f()} ${bad()?}
