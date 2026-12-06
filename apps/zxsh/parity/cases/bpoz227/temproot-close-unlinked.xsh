let root = fs.tempdir()?
let loc = root.host_path()?
run /bin/rm -rf $loc
print (root.close() is Ok(_)) (loc.exists()?)
