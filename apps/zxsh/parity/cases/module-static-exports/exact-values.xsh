use settings as fixture
type Api = exact module { export pure identity(value: Int) -> Int }
let api: Api = fixture
