proc recover(r: Result[Int], again: Bool) -> Result[List[Int], Error] {
  match r {
    Ok(value) => Ok([value])
    Err(failure) => if again { Ok([]) } else { Err(failure) }
  }
}
assert recover(Ok(4), false)? == [4]
assert recover(Err(error.failure("bad")), true)?.is_empty()
assert (recover(Err(error.failure("bad")), false) ?? [9]) == [9]
