proc show(value) { print $value }
proc twice(callback, value) { callback(value); callback(value) }
proc each_item(items, callback) { for item in items { callback(item) } }
proc guarded(callback, flag) { if flag { callback(1) }; 7 }
twice(show, 3)?
twice(show, "text")?
each_item([1, 2], show)?
let kept = guarded(show, true)?
assert kept == 7
