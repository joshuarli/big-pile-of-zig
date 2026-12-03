use aliases
type Api = module { export pure shared(left: Int, right: Int) -> Int }
let api: Api = aliases
print ${api.shared(1, 3)}
