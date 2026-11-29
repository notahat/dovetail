module Row = Dovetail_core.Row
module Scalar = Dovetail_core.Scalar
module Term = Dovetail_core.Term

(* Materialise a row literal as a [Row.t] and hand [continue] the
   [Term.Row_value] arm. The kind is derived eagerly from the values'
   scalar kinds; no storage is touched. *)
let evaluate fields continue =
  let kind = Row.kind_of_fields fields in
  let value = Array.of_list (List.map snd fields) in
  continue (Term.Row_value ({ kind; value } : Row.t))
