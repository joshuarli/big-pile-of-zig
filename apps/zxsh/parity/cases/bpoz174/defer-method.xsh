proc note(text: Str) {
  print $text
}

proc cleanup(root: Path) [fs, error] {
  defer note("call last")
  defer fp"{root}/second.txt".write("second")
  defer p"first.txt".write("first")?
  print "body"
}

cleanup(p".")
print p"first.txt".read_text()?
print p"second.txt".read_text()?
