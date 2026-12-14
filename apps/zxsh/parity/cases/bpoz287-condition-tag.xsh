enum Feedback { Observed(Int), Mutated, Persisted }

pure count(feedback: Feedback) -> Int {
  if let Observed(value) = feedback {
    value
  } else if let Mutated = feedback {
    1
  } else {
    0
  }
}

assert count(Observed(5)) == 5
assert count(Mutated) == 1
assert count(Persisted) == 0
