type Row = {items: List[UInt], stamp: Int}
proc check_failed_updates() {
  var row: Row = {items: [1], stamp: 0}
  defer { print f"{json.encode(row)?}" }
  row.items += if true {
    row.items = [40, 50]
    row.stamp = 9
    [60, -1]
  } else { [80] }
}
check_failed_updates()
