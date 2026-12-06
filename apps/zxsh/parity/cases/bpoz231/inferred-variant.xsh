enum A { X, Y }
enum Fruit { Apple, Banana }
enum Order { Zed, Alpha }
enum Ev { Count(Int), Stop }
error E = Zed | Alpha
error F = Bad(code: Int)
pure f(a: Int) -> Int { a }
let not_variant: Int = .X
let optional_not_variant: Int? = .X
let listed: List[Int] = [.X]
print ${f(.X)}
let common: Error = .X
let dynamic: Any = .X
let near: Fruit = .Appel
let sorted: Order = .Q
let family_sorted: E = .Q
let constructed: E = .Zed
let unknown_payload: F = .Nope(code: 1)
let unknown_tag: Ev = .Other(1)
let text_payload: Str = .X(1)
let arity: Ev = .Count(1, 2)
let optional_arity: Ev? = .Count(1, 2)
let qualified_arity = Count(1, 2)
