let root = fs.tempdir()?
let base = root.host_path()?
let file = fp"{base}/file"
file.write("content")
var invalid_mode = "refused"
match fs.xattr_set(file, "user.xsh-test", b"data", mode: "append") {
  Ok(_) => invalid_mode = "accepted"
  Err(_) => {}
}
var invalid_name_set = "refused"
match fs.xattr_set(file, "user.xsh\0test", b"data") {
  Ok(_) => invalid_name_set = "accepted"
  Err(_) => {}
}
let invalid_name_get = fs.xattr_get(file, "user.xsh\0test") is Err(_)
let invalid_name_remove = fs.xattr_remove(file, "user.xsh\0test") is Err(_)
let missing = fp"{base}/missing"
let missing_list = fs.xattr_list(missing) is Err(is NotFound)
let missing_get = fs.xattr_get(missing, "user.xsh-test") is Err(is NotFound)
let missing_set = fs.xattr_set(missing, "user.xsh-test", b"data") is Err(is NotFound)
let missing_remove = fs.xattr_remove(missing, "user.xsh-test") is Err(is NotFound)
p"effects/observed.txt".write(f"{invalid_mode}\n{invalid_name_set}\n{invalid_name_get}\n{invalid_name_remove}\n{missing_list}\n{missing_get}\n{missing_set}\n{missing_remove}\n")
print $invalid_mode
print $invalid_name_set
print $invalid_name_get
print $invalid_name_remove
print $missing_list
print $missing_get
print $missing_set
print $missing_remove
