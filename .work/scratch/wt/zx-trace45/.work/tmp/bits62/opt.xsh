pure f(a: UInt?) -> Int {(a ?? 0).bit_or(-1)}; let result = f(null); print $result
