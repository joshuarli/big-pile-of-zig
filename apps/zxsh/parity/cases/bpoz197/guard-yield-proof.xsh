stream values(raw: Str?) [] -> Stream[Str] { yield "missing" when raw == null; yield raw }
