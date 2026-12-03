pure bytes_count(value: Bytes) -> Int { value.len() }
pure paths(values) -> Result[List[Path]] { let _ = bytes_count(values[0]); [item as Path for item in values] }
assert paths([b"one", b"two"])?.len() == 2
print "ok"
