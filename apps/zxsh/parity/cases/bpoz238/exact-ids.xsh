test selected {
  assert 1 + 1 == 2
}

proc verified() [error] -> Bool {
  let _ = crypto.ed25519_verify(b"", b"", b"")?
  true
}

test refused {
  assert verified()
}

test skipped {
  test.skip("requires a fixture this case never has")
}
