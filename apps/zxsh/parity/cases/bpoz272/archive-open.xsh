match archive.create(p"out.tar", p"missing", [p"in"], .Tar) {
  Err(.Open {message}) => print $message
  else => print "other"
}
