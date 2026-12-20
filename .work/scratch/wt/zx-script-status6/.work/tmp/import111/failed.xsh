match module.load(p"missing.xsh") { Err(e) => print (e is NotFound) $e.message; Ok(_) => print "unexpected" }
