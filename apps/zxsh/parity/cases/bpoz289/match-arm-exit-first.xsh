proc f(name: Str) [fs, error, process] -> Bytes {
  match fp"{name}".read_bytes() {
    Err(failure) => {
      print "no"
      exit 4
    }
    Ok(data) => data
  }
}
let found = f("/etc/hosts").len() > 0
print found
print f("/nonexistent/x").len()
