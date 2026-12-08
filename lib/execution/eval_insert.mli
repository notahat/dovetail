(** The physical [Insert] operator.

    Evaluates a source sub-plan through the [eval] sub-plan evaluator handed in
    by {!Eval} and writes it into a target table, reporting a one-row
    [(insert_count : int64)] result. The source is a relation, whose every row
    is written, or a row, written as the only one. Every source row is read into
    memory before the first write, so a subquery in the source never sees rows
    the insert has written. Out of scope: choosing the transaction kind, which
    {!Eval.eval_write} has done. *)

module Plan := Dovetail_plan
open Dovetail_core

val evaluate :
  eval:([ `Read | `Write ], 'a) Sub_plan_evaluator.eval ->
  [ `Read | `Write ] Eval_context.t ->
  table_name:string ->
  source:Plan.Physical.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval context ~table_name ~source continue] evaluates [source] and
    writes its rows into [table_name], handing [continue] a one-row relation
    counting the writes. A key collision raises [Failure] with the prefix
    [insert: into "<table_name>"], worded as
    {!Row_writer.write_source_rows_into_table} says. Multi-row inserts commit
    all-or-nothing: a raise aborts the in-flight write transaction, discarding
    earlier writes. *)
