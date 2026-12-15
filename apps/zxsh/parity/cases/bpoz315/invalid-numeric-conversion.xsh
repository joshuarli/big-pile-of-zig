let float = 5.0
let int = 5
let dynamic: Any = "4"
let maybe: Str? = "5"
let a = float as UInt
let b = int as Int
let c = int as Float
let d = dynamic as Int
let e = maybe as Int
let f = "8".parse_int() as Int
print $a $b $c $d $e $f
