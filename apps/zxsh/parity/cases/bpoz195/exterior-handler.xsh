print reached
proc bad() [] { guard let value = Ok(1) else |_| { return }; print $value }
