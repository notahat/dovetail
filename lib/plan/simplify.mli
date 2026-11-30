(** Rearranges a logical plan so that {!Translate} can run it with less work.

    {!Translate} looks for particular shapes of plan, such as a restrict
    directly over a scan, to decide when it can use a key lookup or an indexed
    join. The same query can be written in many ways, and most don't have those
    shapes. This module turns a plan into an equivalent one that is more likely
    to have them. It says nothing about how the plan runs: choosing that is
    {!Translate}'s job.

    It goes between {!Typecheck} and {!Translate}. The plan must have passed
    {!Typecheck}, which is what guarantees that predicates are boolean and that
    their names resolve. The simplified plan gives the same rows and has the
    same type as the original, including the order of its attributes and its
    key. The rows may come in a different order, because relations are sets.

    Currently it only merges adjacent restricts. *)

val simplify : Logical.t -> Logical.t
(** [simplify plan] is [plan] with each run of adjacent restricts merged into
    one, throughout the plan: in every operator's input, in the sources of
    writes, and in subqueries.

    The merged predicate joins the original ones with [and], in the order they
    applied. Merging is safe whatever they hold, including subqueries, because
    they all already saw the same row. *)
