pure input(valid: Bool) -> Result[Int] {
  if valid { Ok(7) } else { Err(error.failure("invalid input")) }
}

proc consume(valid: Bool) [io] -> Result[Unit] {
  match input(valid) {
    Ok(value) => {
      defer { print "cleanup" }
      let label = f"value {value}"
      print $label
    }
    Err(failure) => {
      Err(failure)
    }
  }
}

assert consume(true) is Ok(_)
match consume(false) {
  Ok(_) => assert false
  Err(failure) => assert failure.message == "invalid input"
}

error Step = Invalid(message: Str)

pure typed_input(valid: Bool) -> Result[Int, Step] {
  if valid { Ok(7) } else { Err(Step.Invalid("invalid input")) }
}

proc typed_consume(valid: Bool) [io] -> Result[Unit, Step] {
  match typed_input(valid) {
    Ok(value) => { print $value }
    Err(failure) => Err(failure)
  }
}

assert typed_consume(true) is Ok(_)
assert typed_consume(false) is Err(_)
