proc bad() [] { guard let value = Ok(1) else |a, # keep this comment
  b| { return }; print $value }
