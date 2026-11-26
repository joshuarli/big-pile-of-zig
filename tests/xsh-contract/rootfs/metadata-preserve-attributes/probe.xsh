let root = fs.tempdir()?
let base = root.host_path()?
let source = fp"{base}/source"
source.write("metadata payload")
source.chmod(0o4750)
fs.set_times(source, atime_ns: 1700000001000000000, mtime_ns: 1700000001000000000)
let attribute = "user.ish-fs-metadata"
fs.xattr_set(source, attribute, b"source-value")?
let destination = fp"{base}/destination"
destination.write("stale")
fs.xattr_set(destination, "user.ish-fs-stale", b"remove-this")?
let report = fs.copy_file(source, destination)?
fs.xattr_set(destination, attribute, fs.xattr_get(source, attribute)?)?
fs.xattr_remove(destination, "user.ish-fs-stale")?
destination.chmod(0o4750)
fs.set_times(destination, atime_ns: 1700000001000000000, mtime_ns: 1700000001000000000)
let value = fs.xattr_get(destination, attribute)? == b"source-value"
let stale = !( "user.ish-fs-stale" in fs.xattr_list(destination)? )
let destination_stat = fs.stat(destination)?
let mode = destination_stat.mode.bit_and(0o7777) == 0o4750
let mtime = destination_stat.mtime_ns == 1700000001000000000
let content = destination.read_bytes()? == source.read_bytes()?
let byte_count = report.bytes == 16
p"effects/observed.txt".write(f"{value}\n{stale}\n{mode}\n{mtime}\n{content}\n{byte_count}\n")
print $value
print $stale
print $mode
print $mtime
print $content
print $byte_count
