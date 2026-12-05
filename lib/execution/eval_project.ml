module Plan = Dovetail_plan
open Dovetail_core
open Continuation_syntax

let evaluate ~eval_relation context ~input ~columns continue =
  let* (input_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context input
  in
  let project_row =
    Plan.Projection.project_row input_relation.kind.row_kind columns
  in
  continue
    (Term.Relation_value
       ({
          kind = Plan.Projection.result_kind input_relation.kind columns;
          value = Seq.map project_row input_relation.value;
        }
         : [ `Set | `Bag ] Relation.t))
