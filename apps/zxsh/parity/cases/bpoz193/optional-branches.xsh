pure missing(input: Str?) -> Bool {
  let value: Bytes? = if let s = input { bytes.from_text(s) } else { null }
  value == null
}
pure choose(input: Int?) -> Int? {
  let value: Int? = if let n = input { n } else { null }
  value
}
pure select(flag: Bool) -> Str? {
  let value: Str? = if flag { "yes" } else { null }
  value
}
pure matched(flag: Bool) -> Int? {
  let value: Int? = match flag { true => 1, false => null }
  value
}
print missing(null)
print missing("x")
print (choose(2) ?? 0)
print (choose(null) ?? 0)
print (select(false) ?? "no")
print (matched(false) ?? 0)
