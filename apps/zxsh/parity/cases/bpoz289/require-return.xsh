nominal type Package = {id: Str}
pure validated(value: Any) -> Result[Package] { value.require() }
let item = validated({id: "ok"})?
print $item.id
