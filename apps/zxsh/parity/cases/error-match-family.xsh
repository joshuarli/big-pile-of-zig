error Failure = First | Second
pure status(failure) -> Int {
  match failure {
    Failure.First => 1,
    Failure.Second => 2,
  }
}
pure forward(failure) -> Int { status(failure) }
assert status(.First("first")) == 1
assert status(.Second("second")) == 2
assert forward(.First("again")) == 1
print "ok"
