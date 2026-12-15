##! Event values.
## Public event.
export type RenamedEvent = {id: Int}
## Return an event.
export pure identity(value: RenamedEvent) -> RenamedEvent { value }
