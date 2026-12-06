let root = fs.tempdir()?.host_path()?
let file = fp"{root}/data"
file.write("abc")
print hash.md5(file)?.hex()
print hash.sha1(file)?.hex()
print hash.sha256(file)?.hex()
print hash.sha512(file)?.base64()
let empty = fp"{root}/empty"
empty.write("")
print hash.sha256(empty)?.hex()
print hash.sha256(path: file)?.hex()
match hash.sha256(fp"{root}/absent") {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message.replace(f"{root}", with: "ROOT")}"
}
match hash.md5(root) {
  Ok(_) => print "ok"
  Err(e) => print f"err {e.message.replace(f"{root}", with: "ROOT")}"
}
test.error_kind(hash.sha1(fp"{root}/absent"), "hash-read")
