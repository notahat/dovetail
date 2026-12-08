(** Turns a logical plan into the physical plan that runs it.

    Runs the planning stages in order: {!Typecheck}, then {!Simplify}, then
    {!Translate}. Each surface's own checks, such as SQL's
    [Optional_column_check], come before this, and evaluating the physical plan
    comes after. Every caller that goes from a logical plan to a physical one
    should come through here, so the stages can't drift apart between callers.
*)

open Dovetail_core

val prepare :
  catalog:Catalog.schema ->
  Logical.t ->
  (Physical.t, Typecheck.error list) result
(** [prepare ~catalog logical] typechecks [logical] against [catalog], then
    simplifies and translates it. [catalog] must be a snapshot taken in the
    transaction the physical plan will run in. Returns the typecheck errors, in
    the order {!Typecheck.typecheck} gives them, when [logical] doesn't
    typecheck. Raises [Failure] as {!Translate.translate} does. *)
