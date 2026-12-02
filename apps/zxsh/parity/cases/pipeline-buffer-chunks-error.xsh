pure chunks(input: Bytes, size: Int) { input |> bytes.chunks(size) }
let _ = chunks(b"data", 0)
