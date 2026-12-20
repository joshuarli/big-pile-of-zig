type Object = Map[Str, Any]
let app = {purl: "pkg"}
let results: Map[Str, Object] = {[app.purl]: {size: {bytes: 10, kind: "unpacked"}}, spare: {size: {bytes: 4}}}
assert results.get("pkg")?.has("size")
