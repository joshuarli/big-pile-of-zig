# A list that holds errors of more than one kind is a List[Error].
error Lost = Gone(message: Str)

proc last(problems: List[Error]) [error] -> Result[Int, Error] {
  let _ = Err(problems[problems.len() - 1])?
  problems.len()
}

let problems = [error.failure("plain"), ProcessError.Spawn("spawned", null), Lost.Gone("gone")]
for problem in problems {
  print f"{problem.message} {problem is ProcessError.Spawn {..}} {problem is Lost.Gone {..}}"
}
let record = {errors: problems}
let nested = [record.errors, []]
print f"{nested[0][1].message} {nested[1].len()}"
print f"{[p.message for p in problems if p.message != "gone"].join(",")}"
match last(problems) {
  Ok(count) => { print f"{count}" }
  Err(problem) => { print f"{problem is Lost.Gone {..}} {problem.message}" }
}
var kept: List[Error] = []
for problem in problems |> collect() { kept += [problem] }
print f"{kept.len()}"
