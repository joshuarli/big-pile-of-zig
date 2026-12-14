p"not.zip".write("not a zip")
if let Err(.Corrupt {message: detail}) = archive.list(p"not.zip", .Zip) { print $detail } else { assert false }
match archive.list(p"not.zip", .Zip) { Ok(_) => { print "ok" }, Err(e) => { print $e.message } }
match archive.list(p"not.zip", .Zip) { Ok(_) => { print "ok" }, Err(.Corrupt {message}) => { print $message }, Err(_) => { print "other" } }
if let Err(e) = archive.list(p"not.zip", .Zip) { print $e.message }
