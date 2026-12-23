(** The physical [Insert] operator.

    Evaluates a source sub-plan through the [eval] sub-plan evaluator handed in
    by {!Eval}, writes it into a target table, and yields the rows it wrote,
    under the table's kind. The source is a relation, whose every row is
    written, or a row, written as the only one. Every source row is read into
    memory before the first write, so a subquery in the source never sees rows
    the insert has written. Out of scope: choosing the transaction kind, which
    {!Eval.eval_write} has done. *)

open Dovetail_core
module Plan := Dovetail_plan

val evaluate :
  eval:([ `Read | `Write ], 'a) Sub_plan_evaluator.eval ->
  [ `Read | `Write ] Eval_context.t ->
  table_name:string ->
  source:Plan.Physical.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~eval context ~table_name ~source continue] evaluates [source] and
    writes its rows into [table_name], handing [continue] a relation of those
    rows, in the table's attribute order and with the table's kind, so it holds
    any values the table generated. A key collision, or a key too long to store,
    raises [Failure] with the prefix [insert: into "<table_name>"], worded as
    {!Row_writer.write_source_rows_into_table} says. Multi-row inserts commit
    all-or-nothing: a raise aborts the in-flight write transaction, discarding
    earlier writes. *)
