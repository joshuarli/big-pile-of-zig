type Api = module { export let zed: Str }
let api = module.load(p"two.xsh")?.require(Api)?
print api.keys().join(",")
