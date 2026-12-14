pure label(value: Any) -> Str {
  match value {
    _ is Record => return "record"
    _ is List[Int] => return "ints"
    _ is Null => return "null"
    else => return "other"
  }
}
assert label(false) == "other"
assert label(json.decode(r"""{"a":1}""")?) == "record"
assert label(json.decode("[1,2]")?) == "ints"
assert label(json.decode("[1,\"x\"]")?) == "other"
assert label(json.decode("null")?) == "null"

pure result_label(value: Any) -> Str {
  match value {
    Ok(_) => return "ok"
    Err(_) => return "err"
    else => return "other"
  }
}
print (result_label(json.decode("1")))
print (result_label(json.decode("x")))
print (result_label("x"))
