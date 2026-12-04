pure first(items, marker) -> Int { let _ = marker; items[0] }
assert first([7], "list") == 7
assert first({[0]: 9}, false) == 9
