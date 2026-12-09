let target = p"/nonexistent/bpoz300"
if let Err(e) = linux.file_attrs(target) { print "file_attrs ${e.message}" }
if let Err(e) = linux.set_file_attrs(target, 64) { print "set_file_attrs ${e.message}" }
if let Err(e) = linux.file_version(target) { print "file_version ${e.message}" }
if let Err(e) = linux.set_file_version(target, 7) { print "set_file_version ${e.message}" }
if let Err(e) = linux.file_project(target) { print "file_project ${e.message}" }
if let Err(e) = linux.set_file_project(target, -1) { print "set_file_project ${e.message} ${e.errno ?? -1}" }
let flags = linux.file_attrs(target)?.flags
print "${flags}"
