let r = (-1.5).format_number("o")
if let Ok(v) = r { print $v } else if let Err(e) = r { print "ERR" $e.message }
