open Dovetail_core

let evaluate attribute_values continue =
  let kind = Row.kind_of_attribute_values attribute_values in
  let value = Array.of_list (List.map snd attribute_values) in
  continue (Term.Row_value ({ kind; value } : Row.t))
