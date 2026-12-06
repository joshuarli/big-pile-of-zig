fp"src".mkdir()
fp"src/a.txt".write("alpha\n")
fp"src/sub".mkdir()
fp"src/sub/b.txt".write("bravo bravo bravo bravo\n")
run sh -c "cd src && find . -exec touch -t 200001010000 {} + && /usr/bin/zip -q -X ../pkg.zip a.txt sub/b.txt"
for entry in archive.list(p"pkg.zip", .Zip)? {
  print f"{entry.path.display()} size={entry.size ?? 0} uid={entry.uid ?? 0} mode={entry.mode ?? 0} modified={entry.modified ?? -1}"
}
let from_bytes = archive.list(p"pkg.zip".read_bytes()?, .Zip)?.collect()
assert from_bytes.len() == 2
assert from_bytes[1].path == p"sub/b.txt"
assert from_bytes[0].kind == .File
