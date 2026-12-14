pure sel(value, flag) -> Int { if flag != null { value.y } else { 0 } }
print ${sel({x: 1}, null)}
