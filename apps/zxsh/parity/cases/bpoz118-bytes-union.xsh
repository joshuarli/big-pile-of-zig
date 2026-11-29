pure check(value: Union[Str, Bytes]) -> Bool {
  value is Str
}
print f"{check("text")}"
print f"{check(b"text")}"
pure check_bytes(value: Union[Str, Bytes]) -> Bool {
  value is Bytes
}
print f"{check_bytes("text")}"
print f"{check_bytes(b"text")}"
