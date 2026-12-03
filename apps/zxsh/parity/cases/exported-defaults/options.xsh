##! Render an option with the defaults supplied by this module.

## Print an enabled option.
export proc render(mode = "reading", enabled = true, status = 1) [io] -> Unit {
  if enabled { print f"{mode} {status}" }
}
