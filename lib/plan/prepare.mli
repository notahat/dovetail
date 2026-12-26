(** Turns a logical plan into the physical plan that runs it.

    Runs the planning stages in order: {!Typecheck}, then {!Simplify}, then
    {!Translate}. Each surface's own checks, such as SQL's
    [Optional_column_check], come before this, and evaluating the physical plan
    comes after. Every caller that goes from a logical plan to a physical one
    should come through here, so the stages can't drift apart between callers.
*)

open Dovetail_core

val prepare :
  schema:Schema.t ->
  find_table:(string -> Table_summary.t option) ->
  Logical.t ->
  (Physical.t, Typecheck.error list) result
(** [prepare ~schema ~find_table logical] typechecks [logical] against [schema],
    then simplifies and translates it. [schema] must be a snapshot taken in the
    transaction the physical plan will run in, and [find_table] must find each
    of its tables as it is in that transaction. [schema] can't give the
    summaries itself, because it describes the database's shape and not its
    contents. Returns the typecheck errors, in the order {!Typecheck.typecheck}
    gives them, when [logical] doesn't typecheck. Translate's [Invalid_argument]
    can't happen here, since [find_table] knows every table that a plan names
    once it has typechecked against [schema]. *)
