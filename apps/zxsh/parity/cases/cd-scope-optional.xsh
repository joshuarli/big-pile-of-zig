type Row = {name: Path}
let row: Row? = null
cd (row.name) { print "inside" }
let values: List[Path]? = null
cd (values[0]) { print "inside" }
