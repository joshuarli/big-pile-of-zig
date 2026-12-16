type Row = {name: Str}

proc work(root: Path, name: Str, row: Row, count: Int, ratio: Float) [error] {
  let parsed_literal = Path("tmp/out")
  let same_row = row.require(Row)?
  let raw: Any = {name}
  let same_count = f"{count}".parse_int()?
  print ${parsed_literal} ${same_row.name} ${same_count} ${same_count} ${same_count} ${same_count} ${same_count} ${same_count} ${same_count}
}

proc main() {
  let key= "name"
  var output: Map[Int] = {}
  output[ key ]=1
  let values = [1,2,3]  |>  where true  |>  map .
  if true {
    print ${key}
  } else if false { print "no" } else { print "yes" }
  {
    let inner = "x"
    print ${inner}
  }
}
