enum MetricError { Invalid(Str), Missing }
proc invalid(detail: Str) [error] { Err(Invalid(detail)) }
