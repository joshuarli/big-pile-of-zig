p"plain".write("not executable")?
p"plain".chmod(0o644)?
p"directory".mkdir()?
p"kept".write("precious")?
let missing = run.status ./missing > kept
let plain = run.status ./plain > kept
let directory = run.status ./directory > kept
print ${missing.ok} ${plain.ok} ${directory.ok}
let missing_append = run.status ./missing >> absent-missing 2>> kept
let plain_append = run.status ./plain >> absent-plain
let directory_append = run.status ./directory >> absent-directory
print ${missing_append.ok} ${plain_append.ok} ${directory_append.ok}
let absent = run.status ./missing > absent
print (absent.ok)
let bad_parent = run.status ./plain/child >> absent-child
print (bad_parent.ok)
