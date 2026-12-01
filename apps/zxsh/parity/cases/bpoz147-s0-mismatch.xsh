use bpoz147-s0-fixture as fixture
type Api = module { export pure identity(value: Str) -> Int }
let api: Api = fixture
