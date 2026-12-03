let flag = true
let result: Result[Str] = try { if flag { "yes" } else { "no" } }
assert result? == "yes"
