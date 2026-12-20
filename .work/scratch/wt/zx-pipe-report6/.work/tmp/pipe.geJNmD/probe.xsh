let res = try { run.text false | run cat }
match res {
    Err(e) => print $e.message
    Ok(_) => print "ok"
}
