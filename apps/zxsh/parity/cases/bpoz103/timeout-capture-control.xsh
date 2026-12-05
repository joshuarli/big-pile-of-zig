let out = run.bytes --timeout=5s printf quick
print "${out.len()}"
