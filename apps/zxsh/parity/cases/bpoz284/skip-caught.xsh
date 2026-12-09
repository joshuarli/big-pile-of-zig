proc skip_now(reason: Str) [error] -> Result[Unit, Error] {
  test.skip(reason)
}

test caught {
  let outcome = skip_now("caught by the caller")
  assert outcome is Err(_)
}

test recovered {
  if let Err(failure) = skip_now("recovered") {
    assert failure.message == "recovered"
  }
}
