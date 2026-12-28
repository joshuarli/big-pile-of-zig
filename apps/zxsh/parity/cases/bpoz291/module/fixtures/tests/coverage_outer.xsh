use coverage_helper
use coverage_unused

export pure probe(value: Int) -> Int {
  let adjusted = coverage_helper.probe(value)
  adjusted + 1
}
