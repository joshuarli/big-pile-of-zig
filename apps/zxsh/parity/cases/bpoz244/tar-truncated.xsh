fp"src".mkdir()
fp"src/a.txt".write("alpha\n")
run sh -c "cd src && find . -exec touch -t 200001010000 {} + && COPYFILE_DISABLE=1 tar --format ustar -cf ../pkg.tar a.txt && head -c 1024 ../pkg.tar > ../cut.tar"
print (archive.list(p"cut.tar", .Tar)?.collect().len())
