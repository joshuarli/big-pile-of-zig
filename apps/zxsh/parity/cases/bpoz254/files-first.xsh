let root = fs.tempdir()?
defer root.close()
let dir = root.host_path()?
fp"{dir}/file.txt".write("entry")?
let entry = fs.files(dir, stat: false, gitignore: false) |> first()?
print ${entry.path.name()}
let typed: Any = fs.files(dir, stat: false) |> first()?
fp"{dir}/sub".mkdir()?
match fs.files(fp"{dir}/sub") |> first() {
  Ok(found) => print ${found.path}
  Err(e) => print "empty: ${e.message}"
}
match fs.files(fp"{dir}/missing") |> first() {
  Ok(found) => print ${found.path}
  Err(e) => print "missing: ${e.message}"
}
