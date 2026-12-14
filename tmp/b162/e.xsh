proc reading(root: Path) [fs, error] {
  let text = fp"{root}/absent.txt".read_text()?
  print $text
}
proc tail_reading(root: Path) [fs, error] {
  fp"{root}/absent.txt".read_text()
}
type Builder = proc(root: Path) [fs, process, error] -> Result[Unit]
let c: Builder = reading
assert c(p".") is Err(_)
print "propagated converted"
let t: Builder = tail_reading
print "tail bound"
