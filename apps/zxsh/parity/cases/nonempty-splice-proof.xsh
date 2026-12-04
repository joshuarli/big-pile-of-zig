var trace = ""
pure keep(value) { value }
pure read(values: NonEmpty[Path]) -> Int { values.len() }
pure read_union(values: NonEmpty[Union[Str, Path]]) -> Int { values.len() }
pure guaranteed() -> NonEmpty[Path] { [p"/guaranteed"] }
proc items(value: Str, values: List[Path]) -> List[Path] { trace += value; values }
proc element(value: Str) -> Path { trace += value; p"/x" }
proc main() {
  let empty: List[Path] = []
  let present: NonEmpty[Path] = [p"/y"]
  assert read([@present]) == 1
  assert read([@guaranteed()]) == 1
  assert read_union([@present, "word"]) == 2
  assert read([@items("a", empty), element("b"), @items("c", present)]) == 2
  assert trace == "abc"
  assert read([p"/x", @keep(empty)]) == 1
}
