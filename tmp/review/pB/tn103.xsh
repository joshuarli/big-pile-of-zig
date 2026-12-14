let r = (-9223372036854775808.0).format_number("d")
if let Ok(v) = r { print $v } else if let Err(e) = r { print "ERR" $e.message }
