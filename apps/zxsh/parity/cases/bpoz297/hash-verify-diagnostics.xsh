let p = fp"/tmp/x"
let a = hash.verify_file(p)
let b = hash.verify_file(p, md5: "x", sha1: "y")
let c = hash.verify_file(p, "x")
let d = hash.verify_file(p, crc: "x")
let e = hash.verify_file(1, md5: "x")
let f = hash.verify_file(p, md5: 1)
let h = hash.verify_file(p, path: p)
print "unreached"
