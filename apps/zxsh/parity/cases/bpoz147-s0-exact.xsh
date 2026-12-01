use bpoz147-s0-fixture as fixture
type Api = exact module { export pure identity(value: Int) -> Int, export pure marker() -> Int }
let api: Api = fixture
print ${api.identity(7)}
