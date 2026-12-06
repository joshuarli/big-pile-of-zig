if let Err(e) = linux.open_files(1) { print "open_files ${e.message}" }
if let Err(e) = linux.open_files() { print "open_files default" }
let files = linux.open_files()?.collect()
print files.len()
