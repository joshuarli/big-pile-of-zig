type Row = {name: Str}
proc value() -> Any {
  var row: Row = {name: "x"}
  if "version" in row { row = {name: "y"}; row.version } else { null }
}
