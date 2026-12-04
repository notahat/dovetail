(** The values of an [in]'s subquery, read as they're needed.

    An [in] whose subquery runs once asks, for row after row, whether a value is
    among the subquery's values. This module answers while running the subquery
    at most twice:

    + The first question runs the subquery, stopping at the first match, and
      keeps every value it read. If there's no match, it has read every value,
      so the kept values are complete.
    + Later questions check the kept values first. A value that's there is
      found, and one that isn't is missing if the kept values are complete.
    + Otherwise the subquery runs a second time and reads every value, which
      completes them. It never runs again.

    That's at most N + 2M values read for N questions and M values, instead of
    up to N × M. Reading everything the first time would be simpler, but costs
    more when only one question is asked, which is common inside a correlated
    subquery.

    The kept values use memory for the subquery's distinct values, and last as
    long as the [t], which the caller keeps only while the subquery's answer
    can't change. *)

open Dovetail_core

type t
(** The values read so far, and whether they're all of them. *)

val create : unit -> t
(** [create ()] has read no values. *)

val contains :
  t -> run:((Scalar.value Seq.t -> bool) -> bool) -> Scalar.value -> bool
(** [contains values ~run sought] is whether [sought] is among the subquery's
    values. [run read] runs the subquery, hands [read] its values in order, and
    returns what [read] returns; [read] may stop early. [run] is called only
    when the kept values can't answer, and at most twice over the life of
    [values]. Values compare by structural equality. *)
