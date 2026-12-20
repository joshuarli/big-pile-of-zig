##! Importer.
use shared

## Halves through the namespace held as a value.
export pure through_namespace(value: Int) -> Int {
  let tools = shared
  tools.halve(value)
}
