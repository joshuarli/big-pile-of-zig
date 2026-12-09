proc f(name: Str) [fs, error, process] -> Bytes {
  match fp"{name}".read_bytes() {
    Ok(data) => data
    Err(failure) => {
      print "no"
      exit 4
    }
  }
}
print f("/nonexistent/x").len()
