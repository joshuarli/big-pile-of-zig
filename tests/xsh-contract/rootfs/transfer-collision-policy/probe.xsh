let root = fs.tempdir()?
let base = root.host_path()?
fp"{base}/source".write("new bytes")
fp"{base}/target".write("old bytes")
let refused = fs.copy_file(fp"{base}/source", fp"{base}/target", overwrite: false) is Err(_)
let before = fp"{base}/target".read_text()?
let replaced = fs.copy_file(fp"{base}/source", fp"{base}/target", overwrite: true) is Ok(_)
let after = fp"{base}/target".read_text()?
let retained = fp"{base}/source".read_text()? == "new bytes"
p"effects/observed.txt".write(f"{refused}\n{before}\n{replaced}\n{after}\n{retained}\n")
print $refused
print $before
print $replaced
print $after
print $retained
