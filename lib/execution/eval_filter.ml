module Plan = Dovetail_plan
open Dovetail_core
open Continuation_syntax

let evaluate ~eval_relation ~eval_subquery (context : _ Eval_context.t) ~input
    ~predicate continue =
  let* (input_relation : [ `Set | `Bag ] Relation.t) =
    eval_relation context input
  in
  let evaluate_predicate =
    Eval_expression.resolve ~eval_subquery ~enclosing:context.enclosing
      input_relation.kind.row_kind predicate
  in
  continue
    (Term.Relation_value
       ({
          kind = input_relation.kind;
          value = Seq.filter evaluate_predicate input_relation.value;
        }
         : [ `Set | `Bag ] Relation.t))
