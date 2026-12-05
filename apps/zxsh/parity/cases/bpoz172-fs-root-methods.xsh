let root = fs.tempdir()?
let location = root.host_path()?
root.write(p"note", "kept")?
fp"{location}/sub".mkdir()?
let child = root.open_root(p"sub")?
child.write(p"item", b"child")?
print ${root.exists(p"note")?}
print ${root.read_text(p"note")?}
print ${root.read_text(p"sub/item")?}
print ${child.exists(p"absent")?}
child.close()?
let alias = root
root.close()?
print ${location.exists()?}
match alias.exists(p".") {
  Ok(_) => print "open"
  Err(e) => print $e.message
}
