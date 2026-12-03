proc text() [io] -> Str { print "text"; "aé🙂".upper() }
proc raw() [io] -> Bytes { print "bytes"; bytes.concat([b"a", b"\xffz"]) }
proc offset() [io] -> Int { print "offset"; 1 }
pure suffix() -> Str { let source = "é🙂".upper(); source[1..] }
let result = text()[offset()..]
let data = raw()[offset()..]
assert result == "É🙂"
assert data == b"\xffz"
assert suffix() == "🙂"
print "ok"
