stream lines(file: Path) [fs, error] -> Stream[Str] { yield @file.lines()? }
let input = p"file-lines-lazy.dat"
input.write(b"first\n\xff\n")
for line in lines(input) { print f"line:{line}"; break }
