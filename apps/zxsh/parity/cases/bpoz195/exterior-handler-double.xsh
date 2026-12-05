proc bad() [] { guard let value = Ok(1) else |outside| { |inside| return }; print $value }
