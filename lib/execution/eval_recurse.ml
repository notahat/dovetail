module Storage = Dovetail_storage
module Plan = Dovetail_plan
module Term = Dovetail_core.Term
module Relation = Dovetail_core.Relation
module Row = Dovetail_core.Row

type ('perm, 'a) eval =
  Storage.Engine.environment ->
  'perm Storage.Engine.transaction ->
  Plan.Physical.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
  constraint 'perm = [< `Read | `Write > `Read ]

type ('perm, 'a) eval_relation =
  Storage.Engine.environment ->
  'perm Storage.Engine.transaction ->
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
