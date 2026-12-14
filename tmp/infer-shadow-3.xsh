pure recovered(outcome: Result[Str]) { outcome ?? { |recovered| recovered.message } }
