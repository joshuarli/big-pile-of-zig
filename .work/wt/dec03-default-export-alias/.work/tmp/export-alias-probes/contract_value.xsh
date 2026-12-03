use aliases
type Api = module { export let shared: Int }
let api: Api = aliases
print $api.shared
