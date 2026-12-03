proc read_input() [io] -> Result[Bytes, Error] { io.stdin_bytes() }
assert read_input()? == b""
