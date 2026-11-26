let base = fs.tempdir()?.host_path()?
let dest = fp"{base}/dest"
archive.extract(p"inputs/hardlink.tar", dest, .Tar, strip_components: 1)
let source = fp"{dest}/source.txt"
let copy = fp"{dest}/copy.txt"
let a = (source.read_text()?).trim()
let b = (copy.read_text()?).trim()
let source_info = run.text ls -i $source
let copy_info = run.text ls -i $copy
let same = source_info.trim().split(" ")[0] == copy_info.trim().split(" ")[0]
let observed = f"{a}|{b}|{same}"
p"effects/observed.txt".write(observed)
print $observed
