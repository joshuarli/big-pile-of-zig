##! Predicate fixture.
## Choices.
export enum Choice { Ready, Payload(Int) }
## Errors.
export error Failure = Missing(detail: Str) : NotFound
## Dynamic choice.
export pure dynamic_choice() -> Any { return Ready }
