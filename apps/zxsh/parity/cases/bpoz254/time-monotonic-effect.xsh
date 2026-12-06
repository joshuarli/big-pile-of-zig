proc stamp() [error] -> Result[Int, Error] {
  time.monotonic()
}
print ${stamp()?}
