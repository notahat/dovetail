open Dovetail_core
open Continuation_syntax

(* Open the cursor for the duration of [continue] and hand it a relation
   whose rows are pulled lazily from the live cursor. *)
let evaluate ({ environment; transaction; work_counts; _ } : _ Eval_context.t)
    table_name continue =
  let* relation =
    Table_access.build_table_relation ~work_counts environment transaction
      ~table_name
  in
  continue (Term.Relation_value (relation : [ `Set | `Bag ] Relation.t))
