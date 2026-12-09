# Origin: Err(is Facet) on the typed Result of archive.list and
# archive.extract in Rust XSH 2c92eebef: Corrupt and Truncated carry
# InvalidData, an Open failure is NotFound only for a missing file, and Limit
# and NeedsSeek carry neither.
run sh -c "mkdir -p src && printf hi > src/a.txt && tar cf t.tar -C src a.txt && head -c 700 t.tar > cut.tar && printf garbagegarbage > bad.tar && printf x > z.txt && zip -q z.zip z.txt"
print (archive.list(p"missing.tar", .Tar) is Err(is NotFound))
print (archive.list(p"missing.tar", .Tar) is Err(is InvalidData))
print (archive.extract(p"bad.tar", p"o1", .Tar) is Err(is InvalidData))
print (archive.extract(p"cut.tar", p"o2", .Tar) is Err(is InvalidData))
print (archive.extract(p"cut.tar", p"o3", .Tar) is Err(is NotFound))
print (archive.extract(p"t.tar", p"o4", .Tar, max_entries: 0) is Err(is InvalidData))
print (archive.extract(p"missing.tar", p"o5", .Tar) is Err(is NotFound))
print (archive.extract(p"t.tar", p"o6", .Tar) is Err(is NotFound))
let zs = run.stream --bytes cat z.zip
print (archive.extract(zs, p"o7", .Zip) is Err(is InvalidData))
run rm -rf src o1 o2 o3 o4 o5 o6 o7 t.tar cut.tar bad.tar z.txt z.zip
run sh -c "ls -a | sort"
