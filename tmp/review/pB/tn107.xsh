let r = (-2.5).format_number("X", precision: 20)
if let Ok(v) = r { print $v } else if let Err(e) = r { print "ERR" $e.message }
