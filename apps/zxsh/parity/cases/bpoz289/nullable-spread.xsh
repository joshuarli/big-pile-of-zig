type Entry = {path: Bytes, alternate: Bytes?}
pure reset(item: Entry) -> Entry? {
  return {...item, path: b"a", alternate: null}
}
if let entry = reset({path: b"b", alternate: b"c"}) { print (entry.alternate == null) }
