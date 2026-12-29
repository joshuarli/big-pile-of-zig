
type Row = {items: List[UInt], stamp: Int}
proc check_updates() {
  var row: Row = {items: [], stamp: 0}
  for i in range(16) { row.items += [i] }
  let snapshot = row
  row.items += if true {
    row.items = [40, 50]
    row.stamp = 9
    [60, 70]
  } else {
    [80]
  }
  let expected: List[UInt] = [40, 50, 60, 70]
  assert row.items == expected and row.stamp == 9
  let before_self_append = row.items
  row.items += row.items
  let doubled: List[UInt] = [40, 50, 60, 70, 40, 50, 60, 70]
  assert row.items == doubled and before_self_append == expected
  assert ([0] |> map { |delta| row.items.len() + delta }) == [8]
  assert snapshot.items.len() == 16 and snapshot.items[15] == 15 and snapshot.stamp == 0
}
check_updates()
