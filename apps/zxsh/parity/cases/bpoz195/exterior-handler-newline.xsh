proc bad() [] { guard let value = Ok(1) else |a|
  { return }; print $value }
