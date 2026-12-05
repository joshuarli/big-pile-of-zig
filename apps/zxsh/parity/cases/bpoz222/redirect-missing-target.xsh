run /usr/bin/printf %s "keep me\n" > log
let result = spawn run bpoz-222-no-such-executable > log
test.error_kind(result, "not-found")
run /bin/cat log
