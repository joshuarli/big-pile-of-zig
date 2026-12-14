proc f() -> Result[Unit] {
  run false
  Ok()
}
print ${f() is Err(_)}
