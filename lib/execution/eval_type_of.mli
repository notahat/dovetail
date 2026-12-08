(** The physical [Type_of] operator.

    Reports the static kind of its input as a [Term.*_kind] value, without
    pulling any rows. Out of scope: evaluating the input for its rows — this
    operator only ever inspects shape. *)

module Plan := Dovetail_plan
open Dovetail_core

val evaluate :
  [> `Read ] Eval_context.t ->
  input:Plan.Physical.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate context ~input continue] computes [input]'s static kind and hands
    [continue] the matching [Term.*_kind] arm. Scalar and row inputs
    short-circuit to their own per-rung kind, where a row input is a row
    literal, possibly wrapped in [Requalify]s; every other shape is a relation,
    whose kind comes from [Plan.Physical.kind_of]. No cursors are opened.

    Pre: [input] has passed {!Plan.Typecheck}, so every table it names exists
    and no [Requalify] in it makes two attributes collide. A violation fails
    with [assert false] or with [Failure] from [Plan.Physical.kind_of]. *)
