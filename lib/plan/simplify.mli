(** Rearranges a logical plan so that {!Translate} can run it with less work.

    {!Translate} looks for particular shapes of plan, such as a restrict
    directly over a scan, to decide when it can use a key lookup or a key lookup
    join. The same query can be written in many ways, and most don't have those
    shapes. This module turns a plan into an equivalent one that is more likely
    to have them. It says nothing about how the plan runs: choosing that is
    {!Translate}'s job.

    It goes between {!Typecheck} and {!Translate}. The plan must have passed
    {!Typecheck}, which is what guarantees that predicates are boolean and that
    their names resolve. The simplified plan gives the same rows and has the
    same type as the original, including the order of its attributes and its
    key. The rows may come in a different order: row order is never part of a
    result.

    It does three things:

    - It merges adjacent restricts. The merged predicate joins the original ones
      with [and], in the order they applied. Merging is safe whatever they hold,
      including subqueries, because they all already saw the same row.
    - It moves a restrict over a cross product into the product's sides, so that
      each side is filtered before rows are paired. A join is a restrict over a
      cross product, so this covers joins too. Each conjunct, a part of the
      predicate joined by [and], moves on its own. It moves when all its
      attributes come from one side, unless it has no attributes or has a
      subquery. A moved conjunct goes after any restrict the side already has.
    - It moves a restrict over a project or an [as] below it, closer to any
      table or join there. Each conjunct moves on its own, when all its
      attributes are in the operator's result, unless it has no attributes or
      has a subquery. Its attributes take the names they have below the
      operator. A restrict directly over a renamed table stays put, as in
      [(users as u) | restrict u.active]. {!Translate} can use a key lookup
      there, or use the table as a key lookup join's inner. It couldn't use it
      as the inner with the restrict below the [as].

    Moved conjuncts keep moving down through any more of these operators they
    reach. The ones that can't move stay where they are, in their original
    order.

    A conjunct with a subquery stays put because the names inside the subquery
    could mean something else lower down, and an [only] in it could fail on rows
    it would never have seen. A conjunct that uses an enclosing row's attribute
    stays put too. That attribute isn't in either side of a product, or in the
    result of a project or an [as]. But its name could still match an attribute
    below, one that the project drops or the [as] renames. *)

open Dovetail_core

val simplify : schema:Schema.t -> Logical.t -> Logical.t
(** [simplify ~schema plan] is [plan] rearranged as the module overview
    describes, throughout the plan: in every operator's input, in the sources of
    writes, and in subqueries. [schema] must be the one [plan] passed
    {!Typecheck} with. It gives the attributes of the tables [plan] scans. *)
