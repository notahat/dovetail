open Dovetail_core
module Plan = Dovetail_plan

type ('perm, 'a) eval =
  'perm Eval_context.t ->
  Plan.Physical.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
  constraint 'perm = [< `Read | `Write > `Read ]

type ('perm, 'a) eval_relation =
  'perm Eval_context.t ->
  Plan.Physical.t ->
  ([ `Set | `Bag ] Relation.t -> 'a) ->
  'a
  constraint 'perm = [< `Read | `Write > `Read ]

type eval_subquery = {
  eval_subquery :
    'a.
    enclosing:Row.t list ->
    Plan.Physical.t ->
    ([ `Set | `Bag ] Relation.t -> 'a) ->
    'a;
}
