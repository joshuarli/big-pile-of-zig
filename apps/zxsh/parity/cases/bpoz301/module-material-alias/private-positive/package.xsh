
##! Dynamic package module.
use helper

let prefix = helper.helper_name

pure label_private(value: Str) -> Str {
  return f"{prefix}-{value}"
}

proc emit_private(value: Str) -> Result[Unit] {
  print ${label_private(value)}
}

## Exposes the package name.
export let name = prefix

## Renders a package label.
export pure label(value: Str) -> Str {
  return label_private(value)
}

## Emits the package build value.
export proc build(value: Str) -> Result[Unit, Error] {
  emit_private(value)?
}
