type Event = {action: Int}
proc inner(event: Event) [error] -> Result[Unit] {
  if event.action == 1 { return Err(error.failure("bad")) }
  Ok()
}
proc outer(event) [error] -> Result[Unit] {
  let result = inner(event)
  result
}
let problem: Error = error.failure(message: "local")
let failed: Result[Int] = Err(problem)
assert failed == Err(error.failure("local"))
print $problem.message
match outer({action: 1}) {
  Ok(_) => {}
  Err(failure) => { print $failure.message }
}
proc rejected() { Err(error.failure("no response")) }
let declined: Result[Unit] = rejected()
match declined { Ok(_) => {}
  Err(failure) => { print $failure.message } }
pure consume(value: Error) -> Str { value.message }
pure details(value) -> Str {
  let code = value.errno ?? 0
  if code == 0 { consume(value) } else { "has errno" }
}
print ${details(problem)}
