let r = 0.000012345.format_number("G", precision: 2)
if let Ok(v) = r { print $v } else { print "ERR" }
