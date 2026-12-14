let r = 1.0.format_number("e", precision: 999999)
if let Ok(v) = r { print $v } else if let Err(e) = r { print "ERR" $e.message }
