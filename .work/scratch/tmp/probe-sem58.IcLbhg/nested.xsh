proc p() -> Result[Unit] { return }
proc q() { p()? }
proc r() { q() }

