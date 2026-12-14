p"bad.tar".write("this is not a tar archive at all, but long enough to be read as a header block ............................................................................................................................................................................................................................................................................................................................................................................................................................................................")
match archive.extract(p"bad.tar", p"o1", .Tar) { Ok(_) => { print "ok" }, Err(e) => { print $e.message } }
match archive.extract(p"bad.tar", p"o2", .Tar) { Ok(_) => { print "ok" }, Err(.Corrupt {message}) => { print $message }, Err(.Open {message}) => { print $message }, Err(.Io {message}) => { print $message }, Err(_) => { print "other" } }
match archive.extract(p"missing.tar", p"o3", .Tar) { Ok(_) => { print "ok" }, Err(e) => { print $e.message } }
match archive.extract(p"missing.tar", p"o4", .Tar) { Ok(_) => { print "ok" }, Err(.Open {message}) => { print $message }, Err(_) => { print "other" } }
match archive.list(p"missing.tar", .Tar) { Ok(_) => { print "ok" }, Err(e) => { print $e.message } }
match archive.list(p"missing.tar", .Tar) { Ok(_) => { print "ok" }, Err(.Open {message}) => { print $message }, Err(_) => { print "other" } }
