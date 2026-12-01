use bpoz147-s0-fixture as fixture
type Api = module { export pure identity(value: Int) -> Int }
let api: Api = fixture
print ${api.identity(7)}
