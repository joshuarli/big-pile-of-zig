proc show(text: Str) [io] {
  print f"read {text.trim()}"
}

proc read(file: Path) [fs, io, error] {
  match file.read_text() {
    Ok(text) => show(text)
    Err(failure) => {
      print f"missing {file}"
      return
    }
  }
}

proc main(...argv: List[Str]) [fs, io, error] {
  p"present".write("text\n")?
  read(p"present")
  read(p"missing")
  match p"missing".read_text() {
    Ok(text) => show(text)
    Err(failure) => {
      print "exit"
      exit 3
    }
  }
}
