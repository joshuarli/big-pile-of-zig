let meta = fs.stat(p".")?
print (meta.birth_ns == null)
let file = fs.stat(p"/proc/version")?
print (file.birth_ns == null)
