open Dovetail_core

(* The kind in [result], which is what requalifying a kind gave. *)
let unwrap result =
  match result with
  | Ok kind -> kind
  | Error _ ->
      (* Typecheck rejects a [Requalify] whose input, and a [Create_table]
         whose attributes, repeat a bare name. *)
      assert false

let of_row_kind ~qualifier row_kind =
  unwrap (Row.requalify_kind ~qualifier row_kind)

let of_relation_kind ~qualifier kind =
  unwrap (Relation.requalify_kind ~qualifier kind)
