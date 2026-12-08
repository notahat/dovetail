(** Refuse a SQL condition, in [WHERE] or a join's [ON], that uses an optional
    column.

    Dovetail's missing value, [none], equals itself, so every condition is true
    or false. SQL's [NULL] works differently: a comparison with [NULL] is
    unknown, so [WHERE phone <> '555-1234'] skips a row with no phone. Running a
    SQL condition with Dovetail's rules would quietly give answers a SQL user
    doesn't expect. Until SQL's rules are lowered onto [none], a condition that
    names an optional column is an error. Selecting one is fine.

    {!Dovetail_plan.Typecheck} doesn't know which surface a plan came from, and
    SQL's {!Lower} doesn't see the catalog, so this check is its own pass. Run
    it on a lowered SQL plan before typecheck. Typecheck's errors for an
    optional value in a condition advise a default with [??], which SQL can't
    write, so this check has to report the column first. It skips a column that
    doesn't resolve, or a table that doesn't exist, leaving typecheck to report
    them. *)

open Dovetail_core
module Plan := Dovetail_plan

val check : catalog:Catalog.schema -> Plan.Logical.t -> unit
(** [check ~catalog plan] raises [Failure] with a message naming the first
    optional column found in one of [plan]'s conditions, with tables' types
    taken from [catalog]. The message's prefix is the restrict's [written_as],
    so it names the clause the condition came from, [where:] or [on:]. It
    returns when there's none. [plan] must be one SQL's {!Lower} can produce. *)
