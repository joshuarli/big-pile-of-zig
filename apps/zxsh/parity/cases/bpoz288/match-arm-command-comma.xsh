let values: List[Result[Int]] = [Ok(1), Ok(20)]
for x in values {
  match x {
    Ok(1) => print one,
    Ok(v) => print $v "and" f"{v}",
    Err(_) => print failed,
  }
}
let n = 3
match n {
  3 => eprint three,
  else => print other,
}
let w = 5
match w {
  5 => print "x",
  else => print no,
}
match w {
  5 => print $w,
  else => print no,
}
match w {
  5 => print ab"c",
  else => print no,
}
match w {
  5 => print ${w},
  else => print no,
}
match w {
  5 => print f"{w}" a,
  else => print no,
}
