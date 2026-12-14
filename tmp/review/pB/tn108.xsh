let r = (0.0/0.0).format_number("d")
if let Ok(v) = r { print $v } else if let Err(e) = r { print "ERR" $e.message }
