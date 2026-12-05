module Plan = Dovetail_plan
open Dovetail_core
open Continuation_syntax

let evaluate ~eval_relation context ~input ~columns continue =
  let* (input_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context input
  in
  let projected_kind, project_row =
    Plan.Projection.resolve input_relation.kind columns
  in
  continue
    (Term.Relation_value
       ({
          kind = projected_kind;
          value = Seq.map project_row input_relation.value;
        }
         : [ `Set | `Bag ] Relation.t))
