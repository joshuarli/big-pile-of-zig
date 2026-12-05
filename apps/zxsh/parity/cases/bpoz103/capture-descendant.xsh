let out = run.bytes --timeout=1s sh -c "sleep 3 & printf quick"
print "${out.len()}"
