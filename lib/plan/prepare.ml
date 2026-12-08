open Dovetail_core

let prepare ~(catalog : Catalog.schema) logical =
  (* Translate looks tables up one at a time; the snapshot answers that too. *)
  let find_kind table_name = List.assoc_opt table_name catalog.relation_kinds in
  Typecheck.typecheck ~catalog logical
  |> Result.map (fun typechecked ->
      Translate.translate ~catalog:find_kind
        (Simplify.simplify ~catalog typechecked))
