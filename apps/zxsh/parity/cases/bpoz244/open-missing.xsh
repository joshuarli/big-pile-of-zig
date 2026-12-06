fp"src".mkdir()
fp"src/a.txt".write("alpha\n")
fp"src/b.txt".write("bravo\n")
run sh -c "cd src && find . -exec touch -t 200001010000 {} + && COPYFILE_DISABLE=1 tar --format ustar -cf ../pkg.tar a.txt b.txt"
for entry in archive.list(p"pkg.tar", .Tar)? {
  print (entry.path.display())
  break
}
let entries = archive.list(p"missing.tar", .Tar)?.collect()
print (entries.len())
