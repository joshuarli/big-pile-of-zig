let r = try run.status true >&-
if let Err(e) = r { print $e.kind } else { print "Ok" }
