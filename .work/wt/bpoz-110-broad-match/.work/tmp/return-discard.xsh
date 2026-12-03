proc ready() [error] -> Result[Unit] { return Ok() }
proc branch() [error] -> Int {
  match ready() {
    Ok(value) => return 1
    Err(_) => return 2
  }
}
print ${branch()}
