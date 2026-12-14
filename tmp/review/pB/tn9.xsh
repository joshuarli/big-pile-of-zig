let r = (1.0/0.0).format_number("g")
if let Ok(v) = r { print $v } else { print "ERR" }
