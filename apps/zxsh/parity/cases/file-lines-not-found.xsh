stream lines(file: Path) [fs, error] -> Stream[Str] { yield @file.lines()? }
for line in lines(p"missing-data-for-lines.txt") { print f"line:{line}" }
