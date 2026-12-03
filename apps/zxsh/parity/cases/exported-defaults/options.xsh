export proc render(mode = "reading", enabled = true, status = 1) [io] -> Unit {
  if enabled { print f"{mode} {status}" }
}
