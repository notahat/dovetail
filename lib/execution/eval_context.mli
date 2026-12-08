(** The state that describes one run of a plan.

    {!Eval} makes a context when it starts running a plan, and passes it to the
    operators along with each operator's own details, such as a join's inputs.
    It holds what they all share: where to read from, the rows around the plan,
    and the counts of the work done.

    A subquery runs in a copy of its plan's context that differs only in
    [enclosing]. Both copies hold the same [work_counts], which is mutable, so a
    subquery's work counts towards the whole query's.

    An operator's details don't belong here, and neither do the functions that
    run other plans (see {!Sub_plan_evaluator}). Passing those separately keeps
    it clear from an operator's signature whether it runs other plans. *)

open Dovetail_core
module Storage := Dovetail_storage

type 'perm t = {
  environment : Storage.Engine.environment;
      (** The environment holding the database. *)
  transaction : 'perm Storage.Engine.transaction;
      (** The transaction for all the plan's reads. Its type says whether it can
          also write. Write operators need a context whose transaction can. *)
  enclosing : Row.t list;
      (** The rows around the plan, innermost first, when it is a subquery.
          Empty otherwise. *)
  work_counts : Work_counts.t;
      (** The counts for the whole query, subqueries included. *)
}
  constraint 'perm = [< `Read | `Write ]
