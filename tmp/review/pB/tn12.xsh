let r = (1.0/0.0).format_number("x")
if let Ok(v) = r { print $v } else { print "ERR" }
