# Origin: BPOZ-269. A record literal that names a field twice is rejected.
let r = {b: 1, a: 2, c: 3, a: 4}
