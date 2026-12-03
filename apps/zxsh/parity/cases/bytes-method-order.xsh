proc data() [io] -> Bytes { print "data"; bytes.concat([b"a", b"\xffbc"]) }
proc count() [io] -> Int { print "length"; 2 }
proc start() [io] -> Int { print "offset"; 1 }
let part = data().slice(length: count(), offset: start())
assert part == b"\xffb"
print ${part.base64()}
