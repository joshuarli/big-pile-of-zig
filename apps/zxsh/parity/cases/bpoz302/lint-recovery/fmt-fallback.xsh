pure recover(outcome: Result[Str]) -> Str {
  let selected = outcome ?? { |failure|
    failure.message
  }
  selected
}
