open Dovetail_core

let prepare ~(schema : Schema.t) logical =
  Typecheck.typecheck ~schema logical
  |> Result.map (fun typechecked ->
      Translate.translate ~find_table_kind:(Schema.find_kind schema)
        (Simplify.simplify ~schema typechecked))
