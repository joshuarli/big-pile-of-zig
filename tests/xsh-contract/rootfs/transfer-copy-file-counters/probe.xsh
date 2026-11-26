let root = fs.tempdir()?
let base = root.host_path()?
let source = fp"{base}/source"
source.write("transfer payload")
let dest = fp"{base}/destination"
let report = fs.copy_file(source, dest)?
let content_ok = dest.read_text()? == "transfer payload"
let method_ok = report.method == "read_write" or report.method == "copy_file_range"
p"effects/observed.txt".write(f"{report.bytes}\n{method_ok}\n{content_ok}\n")
print $report.bytes
print $method_ok
print $content_ok
