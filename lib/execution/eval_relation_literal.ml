open Dovetail_core

let evaluate ~kind ~rows continue =
  let value = rows |> List.to_seq |> Seq.map Array.of_list in
  continue (Term.Relation_value ({ kind; value } : [ `Set | `Bag ] Relation.t))
