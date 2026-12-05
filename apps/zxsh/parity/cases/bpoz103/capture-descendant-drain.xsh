let out = run.bytes --timeout=2s sh -c "sleep 3 & head -c 60000 /dev/zero"
print "${out.len()}"
