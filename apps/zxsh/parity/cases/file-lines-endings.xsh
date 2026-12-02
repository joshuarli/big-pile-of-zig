stream lines(file: Path) [fs, error] -> Stream[Str] {
  yield @file.lines()?
  yield "done"
}
let input = p"file-lines-endings.dat"
input.write("first\r\n\nlast\r")
for line in lines(input) { print f"<{line}>" }
