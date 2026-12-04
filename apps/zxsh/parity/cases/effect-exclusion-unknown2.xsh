proc p(callback: Proc) { without time { let _ = callback.call() } }
