type Counts = {covered: List[Int], uncovered: List[Int]}
pure counts() -> Counts { {covered: [3, 4], uncovered: []} }
assert counts() == {covered: ["wrong"], uncovered: []}
