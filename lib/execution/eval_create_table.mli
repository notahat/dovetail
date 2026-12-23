(** The physical [Create_table] operator.

    Creates a new table from a source sub-plan, evaluated through the [eval]
    sub-plan evaluator handed in by {!Eval}. A source that yields a relation
    type gives an empty table of that type; one that yields a relation gives a
    table of the relation's type, seeded with its rows in the same write
    transaction. The rows are all read into memory before the table is made, so
    a subquery in the source never sees the new table. The new table's
    attributes are qualified by its own name, like every stored table's. Out of
    scope: checking the type's shape and that the name is free, which
    [Plan.Typecheck] has done before any create runs, and choosing the
    transaction kind, which {!Eval.eval_write} has done. *)

open Dovetail_core
module Plan := Dovetail_plan

val evaluate :
  eval:([ `Read | `Write ], 'a) Sub_plan_evaluator.eval ->
  [ `Read | `Write ] Eval_context.t ->
  table_name:string ->
  source:Plan.Physical.t ->
  generated_attribute:string option ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval context ~table_name ~source ~generated_attribute continue]
    creates [table_name] from what [source] yields, set to generate
    [generated_attribute], if any, handing [continue] the one-row
    [(created : string)] result. A key collision among a seeding relation's
    rows, or a key too long to store, raises [Failure] with the prefix
    [create: "<table_name>"], worded as
    {!Row_writer.write_source_rows_into_table} says. *)
