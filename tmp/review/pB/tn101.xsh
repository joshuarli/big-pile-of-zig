let r = (-0.5).format_number("x", precision: 0)
if let Ok(v) = r { print $v } else if let Err(e) = r { print "ERR" $e.message }
