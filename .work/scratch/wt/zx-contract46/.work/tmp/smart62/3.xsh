pure widen(n: Result[UInt, Error]) -> Int? { if let Ok(v) = n { v } else { null } }; print (widen(Ok(4)) ?? -1)
