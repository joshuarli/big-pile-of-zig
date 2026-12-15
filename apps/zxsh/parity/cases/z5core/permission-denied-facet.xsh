run mkdir -p fdir/locked
run touch fdir/plain
run chmod 0 fdir/locked
for name in ["locked/x", "nope", "plain"] {
  match fp"fdir/{name}".exists() {
    Ok(present) => print "exists ${present}"
    Err(is PermissionDenied) => print "exists denied"
    Err(_) => print "exists other"
  }
  match fp"fdir/{name}".read_text() {
    Ok(_) => print "read"
    Err(is NotFound) => print "missing"
    Err(is PermissionDenied) => print "denied"
    Err(_) => print "other"
  }
  print (fp"fdir/{name}".read_text() is Err(is PermissionDenied))
}
run chmod 755 fdir/locked
