let out = run.bytes head -c 16777216 /dev/zero
print "${out.len()}"
