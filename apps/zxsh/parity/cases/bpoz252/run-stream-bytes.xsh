let rows = run.stream --bytes printf "a\\nb\\000c"
var joined = b""
for chunk in rows { joined = bytes.concat([joined, chunk]) }
print ${joined == b"a\nb\x00c"}
let big = run.stream --bytes sh -c "head -c 200000 /dev/zero"
var total = 0
for chunk in big { total += chunk.len() }
print $total
let empty = run.stream --bytes true
var count = 0
for chunk in empty { count += 1 }
print $count
let checked = run.stream --bytes printf xyz ?
var checked_total = 0
for chunk in checked { checked_total += chunk.len() }
print $checked_total
let failing = run.stream --bytes sh -c "printf x; exit 3"
for chunk in failing { print ${chunk.len()} }
print "unreachable"
