type Choice = {id: Int?}
error ChoiceError = Missing

proc choose(found: Bool) [error] -> Result[Choice, ChoiceError] {
  return {id: 7} when found
  return Err(.Missing())
}

let choice = choose(true)?
assert choice.id == 7
match choose(false) {
  Ok(_) => assert false
  Err(failure) => assert failure is .Missing
}
