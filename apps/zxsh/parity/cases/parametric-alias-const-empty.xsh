type Box[T] = {value: T, items: List[T] = []}
const empty: List[Int] = []
const record: Box[Int] = {value: 3, items: []}
print ${empty.len()} ${record.items.len()} $record.value
