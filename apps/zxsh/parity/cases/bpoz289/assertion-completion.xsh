proc verify(ok: Bool) [error] {
  assert ok or !ok
  if !ok { test.fail("bad") }
  Ok()
}
print (verify(true) is Ok(_))
print (verify(false) is Err(_))
