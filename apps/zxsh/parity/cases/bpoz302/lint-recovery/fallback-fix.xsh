##! Error fallback block fixture.
pure recover(outcome: Result[Str]) -> Str {
  let selected = match outcome { Ok(value) => value, Err(failure) => failure.message }
  selected
}
