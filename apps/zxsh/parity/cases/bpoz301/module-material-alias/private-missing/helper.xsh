
##! Dynamic helper module.
## Exposes the helper name.
export let helper_name = "demo"

## Renders a helper label.
export pure helper_label(value: Str) -> Str {
  return f"helper:{value}"
}
