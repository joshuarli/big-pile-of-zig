type Word = Union[Str, Path]

let mixed: Word = "hi"
let text = if let value is Str = mixed { value.upper() } else { "none" }
assert text == "HI"

let maybe: Any = p"/tmp/file"
if let path is Path = maybe {
  assert path.name() == "file"
} else {
  assert false
}

let empty: List[Str] = []
let first = if let head is NonEmpty[Str] = empty { head.first() } else { "none" }
assert first == "none"

let computed = p"share/doc"
assert computed is RelPath
let rel = if let known is RelPath = computed { known.normalize().display() } else { "outside" }
assert rel == "share/doc"

let entries: Any = {name: "map"}
let mapped = if let captured is Map[Any] = entries { captured.get("name")?.require(Str)? } else { "none" }
assert mapped == "map"

let value: Any = "hello"
if let _ is Str = value {
  assert value.upper() == "HELLO"
} else {
  assert false
}

let number: Union[Int, Str] = 4
if let s is Str = number {
  assert false
} else {
  assert number == 4
}

print "ok"
