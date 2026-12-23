open Dovetail_core

let prepare ~(schema : Schema.t) ~find_row_count logical =
  Typecheck.typecheck ~schema logical
  |> Result.map (fun typechecked ->
      Translate.translate ~find_table_kind:(Schema.find_kind schema)
        ~find_row_count
        (Simplify.simplify ~schema typechecked))
