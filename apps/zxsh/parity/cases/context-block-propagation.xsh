proc stored() [error] -> Result[Unit] {
  ctx "stored" { return error.fail("data") }
}
let _ = stored()

proc failed() [io, error] -> Result[Unit] {
  ctx "inner" {
    defer { print "cleanup" }
    error.fail("failure")?
  }
}
ctx "outer" { failed()? }
