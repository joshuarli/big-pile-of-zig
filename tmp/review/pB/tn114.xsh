let r = 1.0.format_number("%f")
if let Ok(v) = r { print $v } else if let Err(e) = r { print "ERR" $e.message }
