
type Row = {items: List[UInt], stamp: Int}
proc check_failed_updates(mode: Str) {
  var row: Row = {items: [], stamp: 0}
  for i in range(16) { row.items += [i] }
  let snapshot = row
  defer { print f"{json.encode(row)?} {snapshot.items.len()} {snapshot.stamp}" }
  if mode == "single" {
    row.items += [if true {
      row.items = [40, 50]
      row.stamp = 9
      -1
    } else {
      1
    }]
  } else {
    row.items += if true {
      row.items = [40, 50]
      row.stamp = 9
      [60, -1]
    } else {
      [80]
    }
  }
}
check_failed_updates(args[0])
