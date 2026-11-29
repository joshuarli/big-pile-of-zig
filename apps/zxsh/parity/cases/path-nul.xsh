let text = "a\x00b"
let invalid = fp"{text}"
print $invalid
