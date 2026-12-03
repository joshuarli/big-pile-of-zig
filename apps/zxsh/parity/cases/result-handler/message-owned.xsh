proc fail_with(message: Str) -> Result[Str] { fail message }
var original = "first"
let failure = fail_with(original)
let result = failure ?? { |error| error.message }
original = "second"
let _ = failure
print $result
