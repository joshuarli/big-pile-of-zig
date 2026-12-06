stream lengths(paths: List[Path]) [fs, error] -> Stream[Int] {
  for file in paths {
    let text = file.read_text()?
    yield text.byte_len()
  }
}
proc main() [fs, error] {
  p"a.txt".write("hello")?
  p"b.txt".write("hi")?
  let got = lengths([p"a.txt", p"b.txt"]) |> collect()
  print ${got == [5, 2]}
  let missing = lengths([p"a.txt", p"nope.txt"]) |> collect()
  print "unreached"
}
main()
