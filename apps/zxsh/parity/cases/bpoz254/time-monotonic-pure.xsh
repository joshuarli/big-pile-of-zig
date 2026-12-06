pure stamp() -> Result[Int, Error] {
  time.monotonic()
}
print ${stamp()?}
