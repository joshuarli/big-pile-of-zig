proc checked() -> Result[Unit] {
  let _ = run.status --accept=[0] false
  print "unreachable"
  Ok()
}

proc unchecked() -> Result[Unit] {
  let status = run.status false
  print status.exited_with(1)
  Ok()
}

proc accepted() -> Result[Unit] {
  let status = run.status --accept=[1] false
  print status.exited_with(1)
  Ok()
}

print (checked() is Err(_))
print (unchecked() is Ok(_))
print (accepted() is Ok(_))
