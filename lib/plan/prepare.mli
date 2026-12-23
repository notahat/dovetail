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
  find_row_count:(string -> int option) ->
  Logical.t ->
  (Physical.t, Typecheck.error list) result
(** [prepare ~schema ~find_row_count logical] typechecks [logical] against
    [schema], then simplifies and translates it. [schema] must be a snapshot
    taken in the transaction the physical plan will run in, and [find_row_count]
    must give how many rows a table has in that transaction, or [None] if it
    doesn't exist. The schema doesn't hold the counts, because it describes the
    database's shape and not its contents. Returns the typecheck errors, in the
    order {!Typecheck.typecheck} gives them, when [logical] doesn't typecheck.
    Translate's [Invalid_argument] can't happen here, since [schema] and
    [find_row_count] both know every table that a plan names once it has
    typechecked against [schema]. *)
