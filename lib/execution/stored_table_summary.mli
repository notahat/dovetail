(** Telling planning about the tables in storage.

    Planning can't see storage, so whoever plans a query hands it a function
    that finds a table's {!Dovetail_plan.Table_summary}. This module has that
    function for stored tables. It's here because execution can see both
    libraries, and {!Eval_type_of} needs it as well as the frontend. *)

open Dovetail_core
module Storage := Dovetail_storage
module Plan := Dovetail_plan

val find :
  schema:Schema.t ->
  Storage.Engine.environment ->
  [> `Read ] Storage.Engine.transaction ->
  string ->
  Plan.Table_summary.t option
(** [find ~schema environment transaction table_name] is the summary of the
    stored table named [table_name], or [None] if [schema] doesn't have it. The
    summary can only be used while [transaction] is open.

    Pre: [schema] is {!Storage.Table.catalog_schema} for [transaction]. It's
    passed in so that finding a table doesn't read the catalog each time. *)
