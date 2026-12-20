if fs.tempdir_in(p".work/tmp") is Err(_) { print "err" } else { print "noterr" }
match fs.tempdir_in(p".work/tmp") {
  Err(_) => print "matcherr"
  Ok(_) => print "matchok"
}
