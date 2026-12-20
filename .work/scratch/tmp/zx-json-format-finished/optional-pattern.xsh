let missing: Bool? = null
let done: Result[Unit] = try { if let Ok(_) = missing { assert false }; assert true }
