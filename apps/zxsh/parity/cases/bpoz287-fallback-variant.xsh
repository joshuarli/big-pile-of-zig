enum Reason { Rate, Size }
pure reason(first: Reason?) -> Reason {
  first ?? .Rate
}
assert reason(null) == Rate
assert reason(Size) == Size
