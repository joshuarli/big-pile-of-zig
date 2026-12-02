stream texts() [] -> Stream[Str] { yield "word" }
proc pull(input: Stream[Int]) [error] { for item in input { let _ = item } }
proc main() [error] {
  let source = texts()
  pull(source)
}
