let root = fs.tempdir()?
let base = root.host_path()?
fp"{base}/old.txt".write("alpha\nbeta\ngamma\n")
fp"{base}/script.sh".write("#!/bin/sh\n")
let renamed = patch.apply(base, fp"inputs/rename.patch".read_text()?)?
let changed = patch.apply(base, fp"inputs/mode.patch".read_text()?)?
let old_exists = fp"{base}/old.txt".exists()?
let content = fp"{base}/new.txt".read_text()?
let executable = fp"{base}/script.sh".metadata()?.mode.bit_and(0o111) != 0
fp"effects/observed.txt".write(f"files={renamed.files}\nhunks={renamed.hunks}\nold_exists={old_exists}\n{content}mode_files={changed.files}\nmode_hunks={changed.hunks}\nexecutable={executable}\n")
print f"{renamed.files}\n{renamed.hunks}\n{old_exists}\n{content}{changed.files}\n{changed.hunks}\n{executable}"
