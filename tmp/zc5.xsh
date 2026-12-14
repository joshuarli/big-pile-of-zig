# An ArchiveError shows "Kind: message" and its offset; its message field holds the message alone.
p"bad.tar".write("this is not a tar archive at all, but long enough to be read as a header block ............................................................................................................................................................................................................................................................................................................................................................................................................................................................")
p"not.zip".write("not a zip")
match archive.extract(p"bad.tar", p"o1", .Tar) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
match archive.extract(p"bad.tar", p"o2", .Tar) {
  Ok(_) => print "ok"
  Err(.Io {message, offset, entry, format}) => {
    print $message
    assert offset == 0
    assert entry == null
    assert format == .Tar
  }
  Err(e) => print "other"
}
match archive.extract(p"missing.tar", p"o3", .Tar) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
match archive.extract(p"missing.tar", p"o4", .Tar) {
  Ok(_) => print "ok"
  Err(.Open {message}) => print $message
  Err(_) => print "other"
}
match archive.list(p"missing.tar", .Tar) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
match archive.list(p"missing.tar", .Tar) {
  Ok(_) => print "ok"
  Err(.Open {message}) => print $message
  Err(_) => print "other"
}
match archive.list(p"not.zip", .Zip) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
match archive.list(p"not.zip", .Zip) {
  Ok(_) => print "ok"
  Err(.Corrupt {message, offset}) => {
    print $message
    assert offset == null
  }
  Err(_) => print "other"
}
match archive.create(p"out.tar", p"nodir", [p"x"], .Tar) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
}
for entry in archive.list(p"bad.tar", .Tar)? { print $entry.path }
