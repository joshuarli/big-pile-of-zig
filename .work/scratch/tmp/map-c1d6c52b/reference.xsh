type Object = Map[Str, Any]
let app = {purl: "pkg"}
let results: Map[Str, Object] = {
  [app.purl]: {size: {bytes: 10, kind: "unpacked"}},
  spare: {size: {bytes: 4}},
}
assert "size" in results.get("pkg")?
assert "size" in results.get("spare")?
let counts: Map[Str, Map[Str, Int]] = {[app.purl]: {bytes: 10}}
assert counts.get("pkg")?.get("bytes")? == 10
type Spec = {interpreter: Str?, needed: List[Str], soname: Str?}
pure parsed(spec: Spec) -> Int { spec.needed.len() }
pure sample() -> Int {
  let tool = {interpreter: null, needed: [], soname: null}
  parsed(tool)
}
assert sample() == 0
