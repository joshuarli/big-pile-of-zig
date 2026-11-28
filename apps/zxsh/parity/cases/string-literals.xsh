let a = r"C:\new\t"
let b = """
  line one
    indented
  
  last\tx
  """
let c = r"""
  raw \n here
  """
let d = """same line"""
let f = """

  after blank
  """
let g = r""
print $a
print $b
print $c
print $d
print $f
print "[$g]"
