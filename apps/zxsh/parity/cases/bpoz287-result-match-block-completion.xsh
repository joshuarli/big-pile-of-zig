proc pick(input: Result[Int, Error], reject: Bool) [error] -> Result[Int, Error] {
  match input {
    Ok(n) => n
    Err(failure) => {
      return Err(failure) when reject
      7
    }
  }
}

print pick(Ok(2), false)?
print pick(Err(error.failure("no")), false)?
match pick(Err(error.failure("no")), true) {
  Ok(_) => assert false
  Err(failure) => assert failure.message == "no"
}
