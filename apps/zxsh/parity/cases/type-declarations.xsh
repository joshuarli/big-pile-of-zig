type Row = {a: Int}
type Rows = List[Row>
pure first(rows: List[List[Row>>) -> List[Row> { rows[0] }
var rows: List[Row> = []
assert first([rows]) == []
type Counts = {covered: List[Int], uncovered: List[Int]}
pure counts() -> Counts { {covered: [3, 4], uncovered: []} }
assert counts() == {covered: [3, 4], uncovered: []}
assert 4 > 3
