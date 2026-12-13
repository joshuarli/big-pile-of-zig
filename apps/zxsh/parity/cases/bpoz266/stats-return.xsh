pure make() -> List[Any] {
    let blobs: Map[Int] = {text: 1}
    let row: Any = {blanks: 2, blobs: blobs, code: 3, comments: 4}
    [row]
}
pure erased(row: Any) -> Bool { row is Record }
let rows = make()
print ${erased(rows[0])}
