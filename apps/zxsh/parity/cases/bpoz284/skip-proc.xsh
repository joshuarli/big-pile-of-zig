proc skip_when(skip: Bool, reason: Str) [error] -> Result[Unit, Error] {
  if skip { test.skip(reason) }
}

proc skip_default() [error] -> Result[Unit, Error] {
  test.skip()
}

proc skip_guarded(present: Bool, reason: Str) [error] -> Result[Unit, Error] {
  guard present else { test.skip(reason); return }
  print "present"
}

proc skip_nested(reason: Str) [error] -> Result[Unit, Error] {
  skip_when(true, "nested: {reason}")?
  print "unreached"
}

test propagated {
  skip_when(true, "the host lacks the fixture")?
  assert false
}

test statement {
  skip_when(true, "skipped as a statement")
  assert false
}

test default_message {
  skip_default()?
}

test not_skipped {
  skip_when(false, "unused")?
  print "ran"
}

test guarded {
  skip_guarded(true, "unused")?
  skip_guarded(false, "the guard failed")?
  assert false
}

test nested {
  skip_nested("inner")?
}

test computed {
  let name = "probe"
  skip_when(name.byte_len() > 2, f"computed {name} reason")?
}
