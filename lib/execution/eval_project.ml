open Dovetail_core
module Plan = Dovetail_plan
open Continuation_syntax

let evaluate ~eval_relation context ~input ~items continue =
  let* (input_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context input
  in
  let project_row =
    Plan.Projection.project_row input_relation.kind.row_kind items
  in
  continue
    (Term.Relation_value
       {
         kind = Plan.Projection.result_kind input_relation.kind items;
         value = Seq.map project_row input_relation.value;
       })
