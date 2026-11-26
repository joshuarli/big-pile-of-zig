let root = fs.tempdir()?
let base = root.host_path()?
let file = fp"{base}/file"
file.write("content")
let attribute = "user.xsh-test"
let payload = bytes.concat([b"header\0", bytes.zero(256)?, b"\xfftail"])
var created = "ok"
match fs.xattr_set(file, attribute, payload, mode: "create") {
  Ok(_) => {}
  Err(failure) => {
    if failure.errno == 95 or failure.errno == 45 {
      created = "unsupported"
    } else {
      created = "error"
    }
  }
}
if created == "ok" {
  let roundtrip = fs.xattr_get(file, attribute)? == payload
  let listed = attribute in fs.xattr_list(file)?
  fs.xattr_set(file, "user.xsh-second", b"second")
  fs.xattr_set(file, "user.xsh-third", b"third")
  let names = fs.xattr_list(file)?
  let second = "user.xsh-second" in names
  let third = "user.xsh-third" in names
  let second_value = fs.xattr_get(file, "user.xsh-second")? == b"second"
  var duplicate = "refused"
  match fs.xattr_set(file, attribute, b"other", mode: "create") {
    Ok(_) => duplicate = "accepted"
    Err(_) => {}
  }
  let still = fs.xattr_get(file, attribute)? == payload
  fs.xattr_set(file, attribute, b"", mode: "replace")
  let empty = fs.xattr_get(file, attribute)? == b""
  fs.xattr_set(file, attribute, b"upsert")
  let upserted = fs.xattr_get(file, attribute)? == b"upsert"
  fs.xattr_remove(file, attribute)
  let removed = !(attribute in fs.xattr_list(file)?)
  var get_missing = "missing"
  match fs.xattr_get(file, attribute) {
    Ok(_) => get_missing = "present"
    Err(_) => {}
  }
  var remove_missing = "refused"
  match fs.xattr_remove(file, attribute) {
    Ok(_) => remove_missing = "accepted"
    Err(_) => {}
  }
  var replace_missing = "refused"
  match fs.xattr_set(file, attribute, b"x", mode: "replace") {
    Ok(_) => replace_missing = "accepted"
    Err(_) => {}
  }
  let content_ok = file.read_text()? == "content"
  p"effects/observed.txt".write(f"{roundtrip}\n{listed}\n{second}\n{third}\n{second_value}\n{duplicate}\n{still}\n{empty}\n{upserted}\n{removed}\n{get_missing}\n{remove_missing}\n{replace_missing}\n{content_ok}\n")
  print $roundtrip
  print $listed
  print $second
  print $third
  print $second_value
  print $duplicate
  print $still
  print $empty
  print $upserted
  print $removed
  print $get_missing
  print $remove_missing
  print $replace_missing
  print $content_ok
} else {
  p"effects/observed.txt".write(f"{created}\n")
  print $created
}
