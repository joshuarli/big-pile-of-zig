pure nothing() -> Unit {}
pure mixed(flag: Bool) -> Result[Any] {
  if flag { nothing() } else { 7 }
}
let _ = mixed(true)
