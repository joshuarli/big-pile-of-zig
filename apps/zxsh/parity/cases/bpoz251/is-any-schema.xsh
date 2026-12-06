type TypeContractNested = {values: List[Int?]}
type TypeContractEntry = {path: Path, name: Str, ext: Str, kind: Str}
type TypeContractMetadata = {size: Int}
type TypeContractCounts = {blanks: Int, blobs: Map[Int], code: Int, comments: Int}
type TypeContractWrongCounts = {blobs: Map[Str]}
enum Color { Red, Blue }
proc show(values: List[Bool]) [io] {
  for v in values { print ${v} }
}
let values: List[Int?] = [1, null, 2]
let accepted: Any = [{values, extra: "kept"}]
let rejected: Any = [{values: ["1"]}]
let words: Any = ["a", "b"]
let mixed: Any = [1, 2]
let empty: Map[Int] = {}
let stats: Any = {blanks: 1, blobs: empty, code: 2, comments: 3}
let populated: Map[Int] = {text: 4}
let stats_blob: Any = {blanks: 1, blobs: populated, code: 2, comments: 3}
let number: Any = 3
let red: Color = .Red
let color: Any = red
let file: Any = {path: p"a", name: "a", ext: "", kind: "file"}
show([accepted is List[TypeContractNested], rejected is List[TypeContractNested], words is List[Str], mixed is List[Str], number is List[Str]])
print "--"
show([stats is TypeContractCounts, stats_blob is TypeContractCounts, stats is Record, stats_blob is Record, stats_blob is TypeContractWrongCounts, number is Record, words is Record])
print "--"
show([color is Color, number is Color, file is TypeContractEntry, file is TypeContractMetadata, file is Record])
