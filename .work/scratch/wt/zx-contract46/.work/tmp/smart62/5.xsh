pure use_it(i: Int?) -> Int { i ?? -1 }; pure widen(n: UInt) -> Int { use_it(n) }; print widen(4)
