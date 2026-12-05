proc execute() -> Result[Unit] {
  run false
  Ok()
}

let direct = retry [0ms] {
  print "direct attempt"
  run false
  print "unreachable"
}
print (direct is Err(_))

let called = retry [0ms] {
  print "proc attempt"
  execute()?
  print "unreachable"
}
print (called is Err(_))

let captured = retry [0ms] {
  let message = run.text false
  print $message
}
print (captured is Err(_))

let checked = retry [0ms] {
  let _ = run.status --accept=[0] false
  print "unreachable"
}
print (checked is Err(_))

var count = 0
let eventual = retry [0ms] {
  count += 1
  if count == 1 { run false }
  print "completed after retry"
}
print (eventual is Ok(_))
