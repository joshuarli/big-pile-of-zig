p"bad.tar".write("this is not a tar archive at all, but long enough to be read as a header block ............................................................................................................................................................................................................................................................................................................................................................................................................................................................")
p"not.zip".write("not a zip")
match archive.extract(p"bad.tar", p"o1", .Tar) {
  Ok(_) => print "ok"
  Err(.Io {message, offset, entry, format}) => {
    print $message
    assert offset == 0
    assert entry == null
    assert format == .Tar
  }
  Err(e) => print $e.message
}
match archive.list(p"bad.tar", .Tar) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
match archive.list(p"bad.tar", .Tar) {
  Ok(_) => print "ok"
  Err(.Io {message, offset}) => {
    print "io $message"
    assert offset == 0
  }
  Err(.Corrupt {message, offset}) => {
    print "corrupt $message"
    assert offset == 0
  }
  Err(e) => print "other"
}
match archive.list(p"not.zip", .Zip) {
  Ok(_) => print "ok"
  Err(.Corrupt {message, offset}) => {
    print $message
    assert offset == null
  }
  Err(e) => print "other"
}
match archive.create(p"out.tar", p"nodir", [p"x"], .Tar) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
let _ = archive.list(p"not.zip", .Zip)?
