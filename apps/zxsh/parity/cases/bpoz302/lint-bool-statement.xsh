let xs = [1, 2]
xs == [1, 2] # comment stays
proc note(value: Int) -> Int {
    print "eval ${value}"
    value
}
proc check(n: Int) -> Result[Unit] {
    match n {
        1 => note(0) < note(n),
        else => {},
    }
    note(0) < note(n) and note(n) < note(3)
}
check(1)?
check(5)?
