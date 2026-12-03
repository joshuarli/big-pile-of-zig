use defaults
type Api = module { export let shared: Int }
let api: Api = defaults
print $api.shared
