var closed = 0
stream descend(n) [error] -> Stream[Int] {
  defer { closed += 1 }
  if n == 0 { let value = "bad".parse_int()?; yield value }
  yield @descend(n - 1)
}
proc attempt() [error] -> Result[Unit] {
  for value in descend(4) { print $value }
  Ok()
}
proc main() {
  let result = try { attempt()? }
  assert result is Err(_)
  assert closed == 5
}
