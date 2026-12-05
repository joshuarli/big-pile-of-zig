p"blocker".write("x")?
let caught: Result[Unit] = try {
  tempdir stage at p"blocker/sub" { print "inside" }?
}
match caught {
  Ok(_) => print "ok"
  Err(error) => print $error.message
}
let value = tempdir stage at p"blocker/sub" { 1 }
match value {
  Ok(n) => print $n
  Err(error) => print $error.message
}
tempdir stage at p"blocker/sub" { print "inside" }
print "after"
