type Marker[T] = {name: Str}
type Inner[T] = {value: T?}
type Outer[T] = {inner: Inner[T], markers: List[Marker[T]], keyed: Map[Marker[T]], anchor: T}
type Marked = Marker[Int]
type Holder[T] = {items: List[Marker[T]]}
pure marker() -> Marker[Int] { Marker(name: "return") }
pure listed() -> List[Marker[Int]] { return [Marker(name: "listed")] }
pure wrapped() -> Result[Marker[Int]] { Ok(Marker(name: "wrapped")) }
pure slot(value: Marked) -> Str { value.name }
pure boxed(value) -> Inner[Str] { Inner(value: value) }
pure counted(value: Int) { Outer(inner: Inner(value: null), markers: [], keyed: {}, anchor: value) }
let nested = Outer(inner: Inner(value: null), markers: [Marker(name: "list")], keyed: {first: Marker(name: "map")}, anchor: 7)
let optional: Marker[Int]? = Marker(name: "optional")
let labelled: Map[Marker[Int]] = {k: Marker(name: "annotated")}
let declared: List[Marker[Int]] = []
let alias = declared
let pushed = alias.push(Marker(name: "pushed"))
let extended = declared.extend([Marker(name: "extended")])
let holder: Holder[Str] = Holder(items: [])
let {items: retained} = holder
let kept = retained.push(Marker(name: "retained"))
let field = holder.items.push(Marker(name: "field"))
let returned = listed().push(Marker(name: "returned"))
let keyed: Map[Int, Marker[Int]] = {}
let stored = keyed.set(3, Marker(name: "stored"))
print ${nested.inner.value ?? nested.anchor} ${nested.markers[0].name} ${nested.keyed["first"].name}
print ${marker().name} ${listed()[0].name} ${wrapped()?.name} ${slot(Marker(name: "slot"))}
print ${boxed("s").value ?? "none"} ${counted(4).anchor} ${optional?.name ?? "none"} ${labelled["k"].name}
print ${pushed[0].name} ${extended[0].name} ${kept[0].name} ${field[0].name} ${returned[1].name} ${stored[3].name}
