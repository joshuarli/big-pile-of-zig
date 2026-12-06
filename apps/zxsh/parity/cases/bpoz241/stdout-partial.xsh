# Origin: the documented contract that standard output may hold a partial
# stream (src/modules/compression.rs at the target): a truncated gzip member
# decodes its data to standard output before the failure.
fp"whole.gz".write(b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03\xcbH\xcd\xc9\xc9\x07\x00\x86\xa6\x106\x05\x00\x00\x00")
fp"trunc.gz".write(b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03\xcbH\xcd\xc9\xc9\x07\x00\x86\xa6")
print "before"
compression.transform(fp"whole.gz", null, "gzip", decode: true)?
print ""
fp"whole.gz".remove()?
defer fp"trunc.gz".remove()
compression.transform(fp"trunc.gz", null, "gzip", decode: true)?
print "unreached"
