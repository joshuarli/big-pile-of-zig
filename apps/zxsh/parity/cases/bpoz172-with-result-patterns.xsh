let present = with root = fs.open_root(p".")? { root.exists(p".")? }
print ${present is Ok(true)} ${present is Ok(false)}
let nested = with root = fs.open_root(p".")? { root.read_text(p"absent") }
print ${nested is Ok(Err(_))} ${nested is Ok(Ok(_))}
let failed: Result[Result[Str], Str] = Err("outer")
print ${failed is Ok(Err(_))}
