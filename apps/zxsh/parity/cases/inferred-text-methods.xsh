pure trim(value) { value.trim() }
pure width(value) { value.byte_len() }
pure lines(value) { value.count_lines() }
assert trim("  ready ") == "ready"
assert trim(b"  \xff ") == b"\xff"
assert width("é") == 2
assert lines("one\ntwo") == 2
assert lines(b"one\ntwo") == 2
print "text methods matched"
