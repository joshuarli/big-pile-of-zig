let payload = b"a\x00b\n"
let echoed_small = run.bytes /bin/cat < $payload
print ${echoed_small == payload}
let empty = b""
let empty_output = run.bytes /bin/cat < $empty
print ${empty_output.len()}
let large = bytes.zero(256KiB)?
let echoed = run.bytes /bin/cat < $large
print ${echoed == large}
let text = b"statement\n"
run /bin/cat < $text
run /bin/cat > output < $payload
print ${p"output".read_bytes()? == payload}
run /bin/cat < $payload > second
print ${p"second".read_bytes()? == payload}
