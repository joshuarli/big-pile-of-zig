match archive.list(p"missing.tar", .Tar) {
  Ok(_) => print "listed"
  Err(e) => {
    print "${e is .Io {..}} ${e is .Open {..}} ${e is .Corrupt {..}}"
    if e is .Io {..} { print "io" } else { print "not io" }
    assert e is .Open {..}
    print "asserted"
  }
}
