use types as fixture
type Api = exact module { export pure Count(value: Int) -> Int }
let api: Api = fixture
