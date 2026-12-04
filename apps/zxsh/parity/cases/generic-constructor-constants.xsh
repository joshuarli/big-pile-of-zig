type Inner[T] = {value: T?}
type Outer[T] = {inner: Inner[T], anchor: T, items: List[T] = []}
type Marker[T] = {name: Str}
type Table[K, V] = {entries: Map[K, V]}
type Holder = {inner: Inner[Int]}
const inferred = Outer(inner: Inner(value: null), anchor: 7)
const marked: Marker[Int] = Marker(name: "constant")
const spread = Outer(...{inner: {value: "text"}, anchor: "anchor"})
const prepared = Table(entries: {[3]: "three"})
const listed: List[Inner[Int]] = [Inner(value: null)]
const held = Holder(inner: Inner(value: null))
proc scoped() { const local = Outer(inner: Inner(value: 4), anchor: 5); print $local.anchor }
scoped()
print ${inferred.inner.value ?? inferred.anchor} $marked.name ${spread.inner.value ?? "missing"}
print ${inferred.items.len()} ${prepared.entries[3]} ${listed.len()} ${held.inner.value ?? 9}
