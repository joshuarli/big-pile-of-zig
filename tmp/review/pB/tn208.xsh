let r = (0.0/0.0).format_number("d")
if let Ok(v) = r { print $v }
if let Err(e) = r { print "ERR" $e.message }
