let r = try run.status definitely-missing-xsh-cli >&2
if let Err(e) = r { print $e.kind } else { print "Ok" }
