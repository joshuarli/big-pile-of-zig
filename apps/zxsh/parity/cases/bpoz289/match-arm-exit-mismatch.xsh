proc f(name: Str) [fs, error, process] -> Int {
  match fp"{name}".read_bytes() {
    Ok(data) => data
    Err(failure) => {
      exit 4
    }
  }
}
print f("/etc/hosts")
