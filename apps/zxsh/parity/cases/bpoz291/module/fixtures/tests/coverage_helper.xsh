##! An arithmetic helper for the module coverage fixture.

## Adds one to the input before returning it.
export pure probe(value: Int) -> Int {
  let adjusted = value + 1
  adjusted
}
