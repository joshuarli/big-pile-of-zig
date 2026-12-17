error StoreError = Gone() : Vanished
proc f() [error] -> Result[Int, StoreError] { Err(.Gone()) }
match f() {
  Ok(_) => {}
  Err(is PermissionDenied) => {}
  Err(_) => {}
}
