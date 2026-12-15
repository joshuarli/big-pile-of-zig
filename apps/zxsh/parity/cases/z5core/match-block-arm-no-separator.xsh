pure cell(column: Str) -> Result[Str] {
  match column {
    "A" => "a"
    "MHZ" | "MAXMHZ" => {
      return "-" when column == "MAXMHZ"
      "m"
    } else => Err(error.failure(f"bad {column}"))
  }
}
for c in ["A", "MHZ", "MAXMHZ", "Q"] { match cell(c) { Ok(v) => print $v; Err(e) => print "err ${e.message}" } }
proc show(c: Str) {
  match c {
    "x" => { print "ex" } "y" => { print "why" }
    else => print "other"
  }
}
show("x")
show("y")
show("z")
let value: Result[Int, Str] = Err("details")
match value { Ok(item) => { print $item } Err("details") => { print "failure" } }
