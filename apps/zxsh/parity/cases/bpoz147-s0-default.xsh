use bpoz147-s0-default-fixture as fixture
type Api = module { export pure identity(n: Int = 3) -> Int }
let api: Api = fixture
print ${api.identity()}
