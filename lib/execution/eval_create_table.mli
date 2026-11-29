(** The physical [Create_table] operator.

    Creates a new table from a source sub-plan, evaluated through the [eval]
    recursor handed in by {!Eval}. A source that yields a relation type gives an
    empty table of that type; one that yields a relation gives a table of the
    relation's type, seeded with its rows in the same write transaction. The new
    table's columns are qualified by its own name, like every stored table's.
    Out of scope: checking the type's shape, which [Plan.Typecheck] has done
    before any create runs, and choosing the transaction kind. *)

module Storage = Dovetail_storage
module Plan = Dovetail_plan
module Term = Dovetail_core.Term

val evaluate :
  eval:('perm, 'a) Eval_recurse.eval ->
  Storage.Engine.environment ->
  'perm Storage.Engine.transaction ->
  table_name:string ->
  source:Plan.Physical.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval environment transaction ~table_name ~source continue]
    creates [table_name] from what [source] yields, handing [continue] the
    one-row [(created : string)] result. Fails, before any storage mutation, on
    a relation source with qualified fields (pointing at [unqualify]) or when
    [table_name] already exists. [transaction] is widened to a write
    transaction; the caller has routed write plans accordingly. *)
