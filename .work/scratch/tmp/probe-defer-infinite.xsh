proc descend(n: Int) -> Result[Unit] {
  defer descend(n + 1)
  Ok()
}

descend(0)?
