proc inspect(tag, name: Str) [fs, io, process] {
  match fp"{name}".read_text() {
    Ok(text) => {
      print f"{tag}: read"
      print $text
    }
    Err(failure) => {
      print $failure.message
      print ${failure.errno ?? 0}
      exit 5
    }
  }
}
p"sample.txt".write("hello")
inspect("first", "sample.txt")
inspect("missing", "unavailable-xsh-path.txt")
print "not reached"
