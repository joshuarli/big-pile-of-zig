let root = fs.tempdir()?
let loc = root.host_path()?
fp"{loc}/sub".mkdir()?
fp"{loc}/sub/file".write("x")?
fp"{loc}/sub".chmod(0o500)?
fp"{loc}/locked".mkdir()?
fp"{loc}/locked/file".write("x")?
fp"{loc}/locked".chmod(0o000)?
print (root.close() is Ok(_)) (loc.exists()?)
print (root.close() is Err(_))
