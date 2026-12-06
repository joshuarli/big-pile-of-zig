proc consume(value: Int) [io] -> Unit { print $value }
proc report(row) {
  let label = row.label
  if label == null {
    consume(1)
  } else {
    env ({BPOZ_LABEL: label}) { consume(2) }
  }
}
proc verify() [io, env, error] -> Result[Unit] {
  report({label: null})?
  report({label: "named"})?
  Ok()
}
verify()?
