use published as published
type Api = module { export let workers: Int? }
let api: Api = published
assert api.workers != null
print "widened"
