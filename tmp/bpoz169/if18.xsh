pure wrap(x) { [x] }
let v0 = 0
let v1 = if true { [v0] } else { [v0] }
let v2 = if true { [v1] } else { [v1] }
let v3 = if true { [v2] } else { [v2] }
let v4 = if true { [v3] } else { [v3] }
let v5 = if true { [v4] } else { [v4] }
let v6 = if true { [v5] } else { [v5] }
let v7 = if true { [v6] } else { [v6] }
let v8 = if true { [v7] } else { [v7] }
let v9 = if true { [v8] } else { [v8] }
let v10 = if true { [v9] } else { [v9] }
let v11 = if true { [v10] } else { [v10] }
let v12 = if true { [v11] } else { [v11] }
let v13 = if true { [v12] } else { [v12] }
let v14 = if true { [v13] } else { [v13] }
let v15 = if true { [v14] } else { [v14] }
let v16 = if true { [v15] } else { [v15] }
let v17 = if true { [v16] } else { [v16] }
let v18 = if true { [v17] } else { [v17] }
let w = wrap(v18)
print ${w.len()}
