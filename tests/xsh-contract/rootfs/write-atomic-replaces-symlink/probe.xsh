let root = fs.tempdir()?
let base = root.host_path()?
fp"{base}/target".write("target")
fp"{base}/link".symlink(to: p"target")
root.write_atomic(p"link", "replaced")
var target_text = fp"{base}/target".read_text()?
var link_text = fp"{base}/link".read_text()?
p"effects/observed.txt".write(f"{target_text}\n{link_text}\n")
print $target_text
print $link_text
