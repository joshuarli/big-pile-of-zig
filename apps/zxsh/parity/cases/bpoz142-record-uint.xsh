type R = {x: UInt}
type Inner = {y: UInt}
type Outer = {x: Inner}
type ListRecord = {x: List[UInt]}
type OptionalRecord = {x: UInt?}
let n: Int = 1
let zero: UInt = 0
let r: R = {x: 1}
print (r.x)
let variable: R = {x: n}
let expression: R = {x: n + 1}
let nested: Outer = {x: {y: n}}
let list: ListRecord = {x: [n]}
let optional: OptionalRecord = {x: n}
assert variable.x == 1
assert expression.x == 2
assert nested.x.y == 1
assert list.x[0] == 1
assert (optional.x ?? zero) == 1
var changed: R = {x: 1}
changed = {x: n}
assert changed.x == 1
pure identity(value: R) -> R { value }
pure make(n: Int) -> R { {x: n} }
assert identity({x: n}).x == 1
assert make(n).x == 1
changed = {x: n + 1}
assert changed.x == 2
assert identity({x: 1}).x == 1
assert identity({x: n + 1}).x == 2
pure make_literal() -> R { {x: 1} }
pure make_expression(n: Int) -> R { {x: n + 1} }
assert make_literal().x == 1
assert make_expression(n).x == 2
var nested_changed: Outer = {x: {y: 1}}
nested_changed = {x: {y: n}}
assert nested_changed.x.y == 1
var list_changed: ListRecord = {x: [1]}
list_changed = {x: [n]}
assert list_changed.x[0] == 1
var optional_changed: OptionalRecord = {x: 1}
optional_changed = {x: n}
assert (optional_changed.x ?? zero) == 1
pure nested_identity(value: Outer) -> Outer { value }
pure nested_make(n: Int) -> Outer { {x: {y: n}} }
pure list_identity(value: ListRecord) -> ListRecord { value }
pure list_make(n: Int) -> ListRecord { {x: [n]} }
pure optional_identity(value: OptionalRecord) -> OptionalRecord { value }
pure optional_make(n: Int) -> OptionalRecord { {x: n} }
assert nested_identity({x: {y: n}}).x.y == 1
assert nested_make(n).x.y == 1
assert list_identity({x: [n]}).x[0] == 1
assert list_make(n).x[0] == 1
assert (optional_identity({x: n}).x ?? zero) == 1
assert (optional_make(n).x ?? zero) == 1
type Signed = {x: Int}
type OptionalSigned = {x: Int?}
let u: UInt = 1
let signed: Signed = {x: u}
let optional_signed: OptionalSigned = {x: u}
assert signed.x == 1
assert (optional_signed.x ?? 0) == 1
var signed_changed: Signed = {x: 0}
signed_changed = {x: u}
assert signed_changed.x == 1
pure signed_identity(value: Signed) -> Signed { value }
pure signed_make(value: UInt) -> Signed { {x: value} }
assert signed_identity({x: u}).x == 1
assert signed_make(u).x == 1
let inferred = {x: n}
let from_inferred: R = inferred
assert from_inferred.x == 1
var inferred_changed: R = {x: 1}
inferred_changed = inferred
assert inferred_changed.x == 1
pure inferred_identity(value: R) -> R { value }
pure inferred_return(value: Signed) -> R { value }
assert inferred_identity(inferred).x == 1
assert inferred_return(inferred).x == 1
pure inferred_parameter(value) -> R { value }
assert inferred_parameter({x: 1}).x == 1
let inferred_inner = {y: n}
let outer_from_variable: Outer = {x: inferred_inner}
assert outer_from_variable.x.y == 1
type RecordList = {x: List[Inner]}
let record_list: RecordList = {x: [{y: n}]}
assert record_list.x[0].y == 1
let unsigned_record: R = {x: 1}
let signed_from_record: Signed = unsigned_record
assert signed_from_record.x == 1
let optional_from_record: OptionalSigned = inferred
assert (optional_from_record.x ?? 0) == 1
type OptionalText = {x: Str?}
let text_record = {x: "s"}
let optional_text: OptionalText = text_record
assert (optional_text.x ?? "") == "s"
let raw: Any = {a: -1, x: 1}
let narrowed: Signed = raw.require(Signed)?
let converted: R = narrowed
assert converted.x == 1
