let field = "4"
let a = (field)   as   Int
let b = -(field as Int)
let c = (field as Int) * 2
let d = (field as Int).float()
let e = (field as Int) as UInt
let f = try { (field as Int) }
print $a $b $c $d $e ${f ?? 0}

pure width(text: Str) -> Result[Int] {
  (text as Int)
}

