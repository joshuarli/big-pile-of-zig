error Again = again(message: Str)
pure attempt(message: Str) -> Result[Int, Again] {
  Err(Again.again(message: message))
}

var count = 0
let result: Result[Int, Again] = retry [0ms, 0ms] {
  count += 1
  let message = if count == 3 { "final" } else { "intermediate" }
  defer { print $message }
  attempt(message)?
}
let expected: Result[Int, Again] = Err(Again.again(message: "final"))
assert result == expected
print $count
