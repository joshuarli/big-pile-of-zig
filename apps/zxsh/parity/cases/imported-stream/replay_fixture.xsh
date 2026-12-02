##! Stream procedures for the paired call.

## Yield a value a given number of times.
export stream replay(value, count) {
  for _ in range(count) {
    yield value
  }
}
