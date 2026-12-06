# Origin: == and != between an optional Int or UInt and a plain Int or
# UInt in Rust XSH 2c92eebef (equality_selection: either side matches the
# other's expected type), as tests/xsh/stdlib/archive.xsh compares UInt?
# entry metadata with integer literals.
let mode: UInt? = 0o640
print (mode == 0o640) (mode != 0o640) (0o640 == mode)
let missing: UInt? = null
print (missing == 7) (missing != 7) (missing == null)
let signed = 5
let size: UInt? = 5
print (size == signed) (size == -1)
let count: Int? = 5
let unsigned: UInt = 5
print (count == unsigned) (unsigned == count)
let sizes: List[UInt?] = [12582912, null]
print (sizes[0] == 12582912) (sizes[1] == 12582912)
