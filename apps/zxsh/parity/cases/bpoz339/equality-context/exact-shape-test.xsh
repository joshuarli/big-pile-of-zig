type Import = {name: Str, resolution: Str, path: Str?, library: Str?}
type Node = {path: Str, imports: List[Import]}
type Graph = {schema_version: Int, runtime_revision: Str?, entries: List[Str], modules: List[Node]}

proc graph() [error] -> Result[Graph] {
  {schema_version: 1, runtime_revision: null, entries: ["tool.xsh"], modules: [{path: "tool.xsh", imports: []}]}
}

test comparison_context_uses_only_fresh_empty_fields {
  assert graph()?.modules == [{path: "tool.xsh", imports: []}]
  assert graph()?.modules != [{path: "other.xsh", imports: []}]
  assert graph()?.modules == [{imports: [], path: "tool.xsh"}]
}
