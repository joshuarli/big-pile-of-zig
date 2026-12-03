pure identity(value: Int) -> Int { value }
pure choose(callback = identity) -> Pure { callback }
let callback = choose()
print ${callback.call(7).require(Int)?}

pure offset(value: Int = 8) -> Int { value + 1 }
pure apply(handle: Pure) -> Any { handle.call() }
print ${apply(choose(offset)).require(Int)?}

pure describe(value: Int) -> Str { f"other {value}" }
let selected: Pure = choose(describe)
print ${selected.call(7).require(Str)?}

pure combine(left: Int, right: Int) -> Int { 10 * left + right }
proc mark(value: Int) [io] -> Int { print $value; value }
let both: Pure = combine
print ${both.call(mark(2), mark(3)).require(Int)?}

type Callback = Pure
pure make_identity() -> Callback { return identity }
let typed: Callback = identity
assert make_identity() == typed

pure choose_scale(callback = scale) -> Pure { callback }
pure scale(value: Int, factor: Int = if true { let n = 7; n } else { 0 }) -> Int { value * factor }
let scaler = choose_scale()
print ${scaler.call(5).require(Int)?}
print ${scaler.call(5, 2).require(Int)?}

pure bounded(count: UInt = 2 + 3) -> Int { count }
let has_bound: Pure = bounded
print ${has_bound.call().require(Int)?}
print ${has_bound.call(8).require(Int)?}

pure positive() -> Int { 3 }
pure combine_defaults(count: UInt = positive(), factor: Int = positive()) -> Int { count * factor }
let switched: Pure = combine_defaults
print ${switched.call().require(Int)?}
