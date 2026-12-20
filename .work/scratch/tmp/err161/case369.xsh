type Word = Union[Str, Path]
type Wide = Union[Str, Path, Int]

pure consume(word: Word, wide: Wide, texts: List[Str], number: Union[Int, Float]) -> Int {
  let a: Str = word
  let b: Word = wide
  let c: List[Word] = texts
  let d: Word = 1
  let e = number + 1
  let f = word == 1
  let g = if texts.len() == 0 { "a" } else { p"b" }
  let h: Any = word
  let i: Wide = word
  0
}

print ${consume("a", 1, [], 1)}
