proc ok() -> Result[Unit, Str] { Ok() }
proc again(depth: Int) {
  return when depth == 0
  again(depth - 1)
  return ok() when depth == 3
}
