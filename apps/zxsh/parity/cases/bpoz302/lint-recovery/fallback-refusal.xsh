##! Error fallback refusal fixture.
pure transform(outcome: Result[Str]) -> Str {
  let selected = match outcome { Ok(value) => value.trim(), Err(failure) => failure.message }
  selected
}
pure guarded(outcome: Result[Str]) -> Str {
  let selected = match outcome { Ok(value) if true => value, else => "other" }
  selected
}
pure pattern(outcome: Result[Str]) -> Str {
  let selected = match outcome { Ok(value) => value, Err(is NotFound) => "missing", else => "other" }
  selected
}
pure commented(outcome: Result[Str]) -> Str {
  let selected = match outcome {
    Ok(value) => value
    Err(failure) => {
      # retain this explanation
      failure.message
    }
  }
  selected
}
