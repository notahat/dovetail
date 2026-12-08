open Dovetail_core

(* The kind in [result], which is what requalifying a kind gave, naming
   [function_name] if two attributes collided. *)
let unwrap ~function_name result =
  match result with
  | Ok kind -> kind
  | Error detail ->
      invalid_arg
        (Printf.sprintf "Requalified_kind.%s: %s" function_name detail)

let of_row_kind ~qualifier row_kind =
  unwrap ~function_name:"of_row_kind" (Row.requalify_kind ~qualifier row_kind)

let of_relation_kind ~qualifier kind =
  unwrap ~function_name:"of_relation_kind"
    (Relation.requalify_kind ~qualifier kind)
