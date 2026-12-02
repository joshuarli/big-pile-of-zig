stream lines(file: Path) [fs, error] -> Stream[Str] { yield @file.lines()? }
let input = p"file-lines-long.dat"
var sample = "a"
for i in range(13) { sample += sample }
input.write(sample + "\nend")
for line in lines(input) { print f"{line.byte_len()}" }
