test selected {
  assert 1 + 1 == 2
}

proc joined() -> Str {
  shlex.join(["a", "b"])
}

test refused {
  assert joined() == "a b"
}

test skipped {
  test.skip("requires a fixture this case never has")
}
