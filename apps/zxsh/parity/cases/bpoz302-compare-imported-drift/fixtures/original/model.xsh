##! Event values.
## Public event.
export type Event = {id: Int}
## Return an event.
export pure identity(value: Event) -> Event { value }
