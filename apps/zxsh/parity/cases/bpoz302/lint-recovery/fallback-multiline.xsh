##! Multiline error fallback handler fixture.
enum Choice { Text(Str), Count(Int) }
pure recover(outcome: Result[Choice]) -> Str {
  match match outcome { Ok(value) => value, Err(failure) => Text(
    "fallback",
  ) } {
    Text(text) => text,
    Count(count) => f"{count}",
  }
}
