let root = fs.tempdir()?
let base = root.host_path()?
let src = fp"{base}/source"
src.mkdir()
fp"{src}/file".write("ordinary bytes")
fp"{src}/nested".mkdir()
fp"{src}/nested/leaf".write("nested bytes")
fs.symlink(p"file", fp"{src}/link")?
let dst = fp"{base}/destination"
let stats = fs.copy_tree(src, dst)?
let content_ok = fp"{dst}/file".read_text()? == "ordinary bytes"
let leaf_ok = fp"{dst}/nested/leaf".read_text()? == "nested bytes"
let link_ok = fp"{dst}/link".readlink()?.display() == "file"
p"effects/observed.txt".write(f"{stats.files}\n{stats.dirs}\n{stats.symlinks}\n{content_ok}\n{leaf_ok}\n{link_ok}\n")
print $stats.files
print $stats.dirs
print $stats.symlinks
print $content_ok
print $leaf_ok
print $link_ok
