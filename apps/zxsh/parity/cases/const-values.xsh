# Constants are prepared before anything runs and visible throughout their scope.
print $LATER $SUM $FLAGS
const BASE = 2
const SUM = BASE * 3 + 1
const LATER: Int = (BASE + 1) * 3
const FLAGS = 1 < 2 and "b" > "a" and !false
const NEGATIVE = -9223372036854775807 - 1
const WORD = "con" + "stant"
const SAME = WORD == "constant"
print $NEGATIVE $WORD $SAME
proc early() {
  print $DECLARED_AFTER
}
early()
const DECLARED_AFTER = "hoisted"
pure scaled(n: Int) -> Int {
  const FACTOR = 4
  return n * FACTOR + BASE
}
print scaled(5)
if true {
  print $INNER
  const INNER = SUM + 1
}
