error Failure = Bad(message: Str)
pure failed() { Err(Failure.Bad("bad")) }
