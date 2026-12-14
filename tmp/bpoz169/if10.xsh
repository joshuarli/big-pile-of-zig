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
let w = wrap(v10)
print ${w.len()}
