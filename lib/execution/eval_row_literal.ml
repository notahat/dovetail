open Dovetail_core

let evaluate fields continue =
  let kind = Row.kind_of_fields fields in
  let value = Array.of_list (List.map snd fields) in
  continue (Term.Row_value ({ kind; value } : Row.t))
