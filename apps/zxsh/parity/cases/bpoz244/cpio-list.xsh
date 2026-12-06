fp"src/dir".mkdir()
fp"src/dir/a.txt".write("alpha\n")
run sh -c "cd src && find . -exec touch -t 200001010000 {} + && find . | LC_ALL=C sort | cpio -o --format newc > ../pkg.cpio 2>/dev/null"
let entries = archive.list(p"pkg.cpio", .Cpio)?.collect()
for entry in entries {
  print f"{entry.path.display()} size={entry.size ?? 0} mode={entry.mode ?? 0} kind_file={entry.kind == .File} dir={entry.kind == .Directory}"
}
assert entries |> any .path == p"./dir/a.txt"
run rm pkg.cpio
