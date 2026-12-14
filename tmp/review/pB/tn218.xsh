let r = (-1.0).format_number("d", precision: 999999)
if let Ok(v) = r { print $v }
if let Err(e) = r { print "ERR" $e.message }
