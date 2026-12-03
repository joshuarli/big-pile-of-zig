let problem = "outer"
proc failed() -> Result[Str] { fail "inner" }
let value = failed() ?? { |problem| problem.message }
print $value $problem
