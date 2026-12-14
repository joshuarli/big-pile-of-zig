let r = (-1.0).format_number("f", precision: 999998)
if let Ok(v) = r { print $v }
if let Err(e) = r { print "ERR" $e.message }
