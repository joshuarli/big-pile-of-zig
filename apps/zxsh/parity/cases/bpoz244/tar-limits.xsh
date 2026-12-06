fp"src/dir".mkdir()
fp"src/dir/a.txt".write("alpha\n")
fp"src/dir/b.txt".write("bravo\n")
run sh -c "cd src && find . -exec touch -t 200001010000 {} + && COPYFILE_DISABLE=1 tar --format ustar -cf ../pkg.tar dir"
let selected = archive.list(p"pkg.tar", .Tar, members: [p"dir/b.txt"])?.collect()
assert selected.len() == 1
assert selected[0].path == p"dir/b.txt"
assert archive.list(p"pkg.tar", .Tar, members: [p"dir"])?.collect().len() == 3
print (archive.list(p"pkg.tar", .Tar, max_entries: 3)?.collect().len())
print (archive.list(p"pkg.tar", .Tar, max_entries: 2)?.collect().len())
