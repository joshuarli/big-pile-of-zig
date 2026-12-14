proc reading(root: Path) [fs, error] {
  let text = fp"{root}/absent.txt".read_text()?
  print $text
}
type Builder = proc(root: Path) [fs, process, error] -> Result[Unit]
let c: Builder = reading
assert c(p".") is Err(_)
print "propagated converted"
