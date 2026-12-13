pure row() -> Record { {nsid: 2, data: "page"} }
pure count(items: List[Record]) -> Int { items.len() }
let rows = [{op: "namespace", nsid: 1}, row()]
let reversed = [row(), {op: "namespace", nsid: 1}]
print ${count(rows)} ${count(reversed)}
