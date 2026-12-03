test test_generic_constructor_nested_fields_share_only_occurrence_constraints { |ctx|
  let executed = test.expect(
    ctx,
    r"""type Inner[T] = {value: T?}
type Outer[T] = {inner: Inner[T], anchor: T}
type Marker[T] = {name: Str}
type Marked[T] = {marker: Marker[T], anchor: T}
let first = Outer(inner: Inner(value: null), anchor: 7)
let second = Outer(inner: Inner(value: "inner"), anchor: "outer")
let marked = Marked(marker: Marker(name: "kept"), anchor: 3)
let contextual: List[Marker[Int]] = [Marker(name: "list")]
print ${first.inner.value ?? first.anchor}
print ${second.inner.value ?? "missing"}
print $marked.marker.name
print ${contextual[0].name}
""",
    status: 0,
  )?
  assert executed.stdout == """7
inner
kept
list
"""
}

