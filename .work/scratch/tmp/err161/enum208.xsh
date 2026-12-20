##! Helpers.
## A state.
export enum State: Str { Ready = "ready", Absent = "absent" }
## Returns a state.
export pure current() -> State { Ready }
