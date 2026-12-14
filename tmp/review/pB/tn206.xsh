let r = (-0.0).format_number("f", precision: 1)
if let Ok(v) = r { print $v }
if let Err(e) = r { print "ERR" $e.message }
