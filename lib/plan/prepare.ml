open Dovetail_core

let prepare ~(catalog : Catalog.schema) logical =
  Typecheck.typecheck ~catalog logical
  |> Result.map (fun typechecked ->
      Translate.translate
        ~find_table_kind:(Catalog.find_kind catalog)
        (Simplify.simplify ~catalog typechecked))
