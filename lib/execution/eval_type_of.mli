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
(** [evaluate context ~input continue] hands [continue] [input]'s static kind,
    as the matching [Term.*_kind] arm. {!Plan.Physical.term_kind_of} works the
    kind out, looking tables up in [context]'s transaction. No cursors are
    opened.

    Pre: [input] has passed {!Plan.Typecheck}, so every table it names exists
    and no [Requalify] in it makes two attributes collide, and it isn't itself a
    type. A violation fails with [assert false] or with [Invalid_argument] from
    {!Plan.Physical.term_kind_of}. *)
