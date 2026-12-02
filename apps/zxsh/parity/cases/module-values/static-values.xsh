use published as published
type Api = module {
  export let workers: Int
  export optional let label: Str?
  export optional let missing: Str
  export let marker: Int
}
let api: Api = published
print $api.workers $api.marker
assert api.label == null
