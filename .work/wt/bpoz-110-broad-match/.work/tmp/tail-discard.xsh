proc ready() [error] -> Result[Unit] { return Ok() }
proc branch() [error] -> Int {
  match ready() {
    Ok(value) => 1
    Err(_) => 2
  }
}
print ${branch()}
