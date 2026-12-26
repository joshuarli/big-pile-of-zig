# A record update may set any field to null, also one that held a record.
type Lease = {address: Str, until: Int?}
type Held = {name: Str, lease: Lease?}

pure lease() -> Lease { Lease(address: "a", until: 3) }
pure held() -> Held { Held(name: "h", lease: lease()) }

let shorter = {...held(), lease: {...lease(), until: null}}
let none = {...shorter, lease: null}
print f"{none == held()} {shorter == held()} {none.lease is null}"
let typed: Held = none
print f"{typed.lease?.address ?? "no lease"} {typed == {...held(), lease: null}}"
let cleared = {...{a: 1}, a: null, b: null}
print f"{cleared == {a: null, b: null}}"
let plain = {...{a: 1, b: "x"}, a: null}
print f"{plain.a is null} {plain.b}"
