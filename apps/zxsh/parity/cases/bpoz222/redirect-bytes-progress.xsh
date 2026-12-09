let payload = bytes.concat([b"0123456789abcdef" for i in range(8192)])
let child = spawn run /bin/sh -c "tries=0; until test -f release; do test \"\$tries\" -lt 200 || exit 21; tries=\$((tries + 1)); sleep 0.05; done; exec wc -c" < $payload ?
run touch release
let status = wait child?
assert status.ok
