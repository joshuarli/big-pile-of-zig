let r = 1e308.format_number("f", precision: 1000000)
if let Ok(v) = r { print $v }
if let Err(e) = r { print "ERR" $e.message }
