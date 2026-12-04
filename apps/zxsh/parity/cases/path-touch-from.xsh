let source = p".work/tmp/zxsh-touch-source"
let destination = p".work/tmp/zxsh-touch-dest"
source.write("source")
destination.write("kept")
destination.touch_from(reference: source)?
assert destination.read_text()? == "kept"
match destination.touch_from(".work/tmp/zxsh-touch-missing") {
  Ok(_) => assert false
  Err(error) => assert error.message == "No such file or directory (os error 2)"
}
print "touch ok"
