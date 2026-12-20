pure p() -> Result[Bool] { Ok(true) }
pure b() {
  if true and p() { return true }
  false
}
