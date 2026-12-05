pure collect_values(values: Result[List[Int]]) -> List[Int] { values |> collect }
proc bad() [error] -> Result[List[Int]] { fail "outer" }
let ok: Result[List[Int]] = Ok([1,2])
print ${collect_values(ok).len()}
print ${collect_values(bad()).len()}
print "end"
