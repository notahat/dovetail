open Dovetail_core
open Continuation_syntax

let evaluate context ~table_name continue =
  let* relation = Table_access.build_table_relation context ~table_name in
  continue (Term.Relation_value (relation : [ `Set | `Bag ] Relation.t))
