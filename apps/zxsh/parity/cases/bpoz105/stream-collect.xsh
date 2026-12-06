# Origin: .collect() on a local stream binding in Rust XSH 2c92eebef, as
# tests/xsh/stdlib/archive.xsh collects an archive listing: the binding is
# drained to a list once, and a second collect finds it empty; a listing
# that fails when pulled ends the script with its ArchiveError.
run sh -c "mkdir -p src && printf hi > src/a.txt && tar cf t.tar -C src a.txt && head -c 1024 t.tar > cut.tar"
let listing = archive.list(p"t.tar", .Tar)?
print listing.collect().len()
let s = run.stream --text sh -c "printf 'a\nb\nc\n'"
let lines = s.collect()
print lines.len()
print lines[2]
let again = s.collect()
print again.len()
let cut = archive.list(p"cut.tar", .Tar)?
run rm -rf src t.tar cut.tar
run sh -c "ls -a | sort"
print cut.collect().len()
