##! Imported Unit procedure with a propagated error.
## Propagates an integer parsing error.
export proc parse() [error] {
  let _ = "bad integer".parse_int()?
}
