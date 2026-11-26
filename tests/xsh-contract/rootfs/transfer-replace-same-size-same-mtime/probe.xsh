let root = fs.tempdir()?
let base = root.host_path()?
fp"{base}/source".write("new bytes")
fp"{base}/target".write("old bytes")
fs.set_times(fp"{base}/source", mtime_ns: 1700000500321000000)?
fs.set_times(fp"{base}/target", mtime_ns: 1700000500321000000)?
let replaced = fs.copy_file(fp"{base}/source", fp"{base}/target", overwrite: true) is Ok(_)
let after = fp"{base}/target".read_text()?
p"effects/observed.txt".write(f"{replaced}\n{after}\n")
print $replaced
print $after
