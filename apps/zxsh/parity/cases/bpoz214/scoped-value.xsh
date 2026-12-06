error StepError = Failed(message: Str)

for index in [1, 2, 3] {
  defer { print $index }
  errdefer { print "loop error" }
  continue when index == 1
  break when index == 2
}

let data: Result[Int, StepError] = {
  defer { print "block defer" }
  errdefer { print "block error" }
  Err(StepError.Failed(message: "data"))
}
match data {
  Ok(_) => print "ok"
  Err(failure) => print f"stored: {failure.message}"
}
