let prepare ~schema ~find_table logical =
  Typecheck.typecheck ~schema logical
  |> Result.map (fun typechecked ->
      Translate.translate ~find_table (Simplify.simplify ~schema typechecked))
