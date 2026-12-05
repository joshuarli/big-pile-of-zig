p"b.probe".write("")
p"a.probe".write("")
p".hidden.probe".write("")
p"literal{value}".write("")
assert g"*.probe" == [p"a.probe", p"b.probe"]
assert g".*.probe" == [p".hidden.probe"]
assert g"literal{value}" == [p"literal{value}"]
assert g"""\x61.probe""" == [p"a.probe"]
let with_newlines = g"""
  a.probe
  """
assert with_newlines == []
assert g"missing*" == []
