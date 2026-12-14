let r = (-9223372036854775808.0).format_number("d")
if let Ok(v) = r { print $v }
if let Err(e) = r { print "ERR" $e.message }
