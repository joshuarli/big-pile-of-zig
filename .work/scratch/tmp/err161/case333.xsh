type Word = Union[Str, Path]
type Named = {name: Str}
type Shape = Union[Named, List[Str]]
type Number = Union[Int, Float]

proc consume(word: Word, shape: Shape, number: Number) [process, error] {
  let a = word.name()
  let b = shape.name
  let c = shape[0]
  for part in shape {
    print $part
  }

  let d = number < 2
  let e = f"{word}"
  run echo $number ?
  print $e
}

consume("a", ["b"], 1)?
