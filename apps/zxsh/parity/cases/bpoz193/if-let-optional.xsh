pure missing(input: Str?) -> Bool {
  let value: Bytes? = if let s = input { bytes.from_text(s) } else { null }
  value == null
}
pure length(input: Str?) -> Int? {
  let value: Int? = if let s = input { null } else { 5 }
  value
}
print (missing(null))
print (missing("present"))
print (length(null) ?? 0)
print (length("present") ?? 0)

pure checked(flag: Bool) -> Bytes? {
  let source: Result[Str, Str] = if flag { Ok("present") } else { Err("absent") }
  let value: Bytes? = if let Ok(s) = source { bytes.from_text(s) } else { null }
  value
}
pure tail(input: Str?) -> Bytes? {
  if let s = input { bytes.from_text(s) } else { null }
}
print (checked(false) == null)
print (checked(true) == bytes.from_text("present"))
print (tail(null) == null)
print (tail("present") == bytes.from_text("present"))

pure empty(input: Str?) -> List[Str]? {
  let value: List[Str]? = if let s = input { [] } else { null }
  value
}
print (empty(null) == null)
print (empty("present")?.len() ?? -1)

pure empty_else(input: Str?) -> List[Str]? {
  let value: List[Str]? = if let s = input { null } else { [] }
  value
}
print (empty_else(null)?.len() ?? -1)
print (empty_else("present") == null)
