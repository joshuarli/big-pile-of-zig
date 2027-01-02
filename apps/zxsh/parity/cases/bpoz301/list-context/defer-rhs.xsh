type Row = {items: List[UInt], stamp: Int}
proc update() {
  var row: Row = {items:[1], stamp:0}
  defer { print f"{json.encode(row)?}" }
  row.items += if true {
    defer { row.stamp = 9 }
    [2, -1]
  } else { [3] }
}
update()
