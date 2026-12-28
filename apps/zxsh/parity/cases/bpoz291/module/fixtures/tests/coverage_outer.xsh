##! The coverage test's imported procedure.

use coverage_helper
use coverage_unused

## Calls the helper before adjusting the returned value.
export pure probe(value: Int) -> Int {
  let adjusted = coverage_helper.probe(value)
  adjusted + 1
}
