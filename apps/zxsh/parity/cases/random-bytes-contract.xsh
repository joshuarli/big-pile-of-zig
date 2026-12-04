  assert (random.bytes(0)?).is_empty()
  assert (random.bytes(count: 1)?).len() == 1
  assert (random.bytes(4096)?).len() == 4096
  assert random.bytes(64)? != random.bytes(64)?
  match random.bytes(-1) {
    Ok(_) => assert false
    Err(error) => {
      assert error.message == "count cannot be negative"
      assert (error.errno ?? -1) == -1
    }
  }
  match random.bytes(9223372036854775807) {
    Ok(_) => assert false
    Err(error) => {
      assert error.message == "Cannot allocate memory (os error 12)"
      assert (error.errno ?? -1) == 12
    }
  }
  print "random contract ok"
