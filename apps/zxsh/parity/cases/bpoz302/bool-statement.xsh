let xs = [1, 2]
xs == [1, 2]   
xs == [2, 1]  # c
proc note(value: Int) -> Int {
    value
}
proc check(n: Int) -> Result[Unit] {
    match n {
        1 => note(0) < note(n) ,
        2 => (note(0) < note(n)),
        3 => note(0) < note(n) # hm
        4 => { note(0) < note(n) }
        else => {},
    }
    note(0) < note(n)  # x
    (note(1) < note(2))
}
check(1)?
