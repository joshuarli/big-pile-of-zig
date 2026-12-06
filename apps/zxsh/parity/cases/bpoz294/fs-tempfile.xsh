let scratch = fs.tempfile()?
print f"path {scratch.path}"
let host = scratch.root.host_path()?
let file = fp"{host}/{scratch.path}"
print f"empty {file.read_text()? == ""} mode {fs.stat(file)?.mode.bit_and(0o777)} dir {fs.stat(host)?.mode.bit_and(0o777)}"
scratch.root.write(r"file", "data")?
print scratch.root.read_text(r"file")?
let other = fs.tempfile()?
print f"distinct {other.root.host_path()? != host}"
scratch.root.close()?
print f"removed {! host.exists()?}"
other.root.close()?
