# Origin: archive.list and archive.extract over a Stream[Bytes] from
# run.stream --bytes in Rust XSH 2c92eebef: a stream source is drained and
# listed whole at the call, so a limit fails the call itself, and ZIP refuses
# it with NeedsSeek.
run sh -c "mkdir -p src/dir && printf streamed > src/dir/a.txt && tar cf t.tar -C src dir && printf x > z.txt && zip -q z.zip z.txt"
let listing_stream = run.stream --bytes cat t.tar
let listed = archive.list(listing_stream, .Tar)?.collect()
print (listed.len() == archive.list(p"t.tar", .Tar)?.collect().len())
let tar_stream = run.stream --bytes cat t.tar
archive.extract(tar_stream, p"out", .Tar)
print (p"out/dir/a.txt".read_text()?)
let zip_stream = run.stream --bytes cat z.zip
print (archive.list(zip_stream, .Zip) is Err(.NeedsSeek {..}))
let second = run.stream --bytes cat z.zip
print (archive.extract(second, p"zout", .Zip) is Err(.NeedsSeek {..}))
print p"zout".exists()?
let counted = run.stream --bytes cat t.tar
print (archive.list(counted, .Tar, max_entries: 1) is Err(.Limit {..}))
print (archive.list(p"t.tar", .Tar, max_entries: 1) is Err(.Limit {..}))
run rm -rf src out t.tar z.txt z.zip
run sh -c "ls -a | sort"
