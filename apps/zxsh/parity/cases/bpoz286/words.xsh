##! Word helpers for the value-call-qualified case.

## Splits text on spaces.
export pure parse_words(text: Str) -> List[Str] {
  return text.split(" ")
}

## Returns its text unchanged.
export pure observed(text: Str) -> Str {
  return text
}
