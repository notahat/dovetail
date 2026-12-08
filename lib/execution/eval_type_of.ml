module Storage = Dovetail_storage
module Plan = Dovetail_plan
open Dovetail_core

let evaluate ({ environment; transaction; _ } : _ Eval_context.t) ~input
    continue =
  let find_table_kind table_name =
    Storage.Table.find_kind environment transaction ~table_name
  in
  match Plan.Physical.term_kind_of ~find_table_kind input with
  | Scalar scalar_kind -> continue (Term.Scalar_kind scalar_kind)
  | Row row_kind -> continue (Term.Row_kind row_kind)
  | Relation relation_kind -> continue (Term.Relation_kind relation_kind)
  (* Lower rejects a [type] over a type, so [input] never yields a kind. *)
  | Kind _ -> assert false
