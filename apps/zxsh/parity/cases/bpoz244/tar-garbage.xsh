fp"src".mkdir()
fp"src/a.txt".write("alpha\n")
run sh -c "cd src && find . -exec touch -t 200001010000 {} + && COPYFILE_DISABLE=1 tar --format ustar -cf ../pkg.tar a.txt && cat ../pkg.tar > ../garbage.tar && printf 'appended payload' >> ../garbage.tar"
print (archive.list(p"garbage.tar", .Tar)?.collect().len())
