let root = fs.tempdir()?
let base = root.host_path()?
let target = fp"{base}/target"
let link = fp"{base}/link"
target.write("content")
link.symlink(to: p"target")
let attribute = "user.xsh-follow"
var created = "ok"
match fs.xattr_set(link, attribute, b"target") {
  Ok(_) => {}
  Err(failure) => {
    if failure.errno == 1 or failure.errno == 95 or failure.errno == 45 {
      created = "unsupported"
    } else {
      created = "error"
    }
  }
}
if created == "ok" {
  let target_value = fs.xattr_get(target, attribute)? == b"target"
  let link_value = fs.xattr_get(link, attribute)? == b"target"
  let nofollow_absent = !(attribute in fs.xattr_list(link, follow_symlinks: false)?)
  let nofollow_get = fs.xattr_get(link, attribute, follow_symlinks: false) is Err(_)
  var changed = "refused"
  var nofollow_ok = false
  match fs.xattr_set(link, attribute, b"link", follow_symlinks: false) {
    Ok(_) => {
      changed = "accepted"
      nofollow_ok = fs.xattr_get(link, attribute, follow_symlinks: false)? == b"link"
    }
    Err(failure) => {
      if failure.errno == 1 or failure.errno == 95 or failure.errno == 45 {
        changed = "unsupported"
        nofollow_ok = true
      }
    }
  }
  let link_changed = nofollow_ok
  let target_unchanged = fs.xattr_get(target, attribute)? == b"target"
  fs.xattr_remove(link, attribute)
  let removed = fs.xattr_get(target, attribute) is Err(_)
  p"effects/observed.txt".write(f"{target_value}\n{link_value}\n{nofollow_absent}\n{nofollow_get}\n{nofollow_ok}\n{link_changed}\n{target_unchanged}\n{removed}\n")
  print $target_value
  print $link_value
  print $nofollow_absent
  print $nofollow_get
  print $nofollow_ok
  print $link_changed
  print $target_unchanged
  print $removed
} else {
  p"effects/observed.txt".write(f"{created}\n")
  print $created
}
