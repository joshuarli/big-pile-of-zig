pure copy(value) { value }
let rows = copy({inner: [{values: []}, {values: [10]}]})
assert rows.inner[0].values == []
assert rows.inner[1].values == [10]
