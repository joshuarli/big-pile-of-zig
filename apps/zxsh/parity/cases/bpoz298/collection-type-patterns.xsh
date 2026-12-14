enum State: Str { Ready = "ready" }
let wire: Map[Int, Str] = {[1]: "ready"}
let tagged: Map[Int, State] = {[1]: Ready}
let raw_map: Any = wire
let typed_map: Any = tagged
let raw_list: Any = ["ready"]
let typed_list: Any = [Ready]
let record: Any = {name: "Ada"}
let text_map: Map[Any] = {name: "Ada"}
let actual_map: Any = text_map
match raw_map { _ is Map[UInt, State] => print "raw map matched"; else => print "raw map rejected" }
match typed_map { m is Map[UInt, State] => print (m.get(1)? == Ready); else => print "typed map rejected" }
match raw_list { _ is List[State] => print "raw list matched"; else => print "raw list rejected" }
match typed_list { items is List[State] => print (items[0] == Ready); else => print "typed list rejected" }
match record { _ is Map[Any] => print "record matched as map"; else => print "record rejected as map" }
match actual_map { m is Map[Any] => print (m.get("name")? == "Ada"); else => print "map rejected" }
