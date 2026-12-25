(** The kind-discipline and attribute-resolution checks a query must pass before
    {!Translate} and {!Eval} run.

    {!typecheck} walks a {!Logical.t} against a snapshotted {!Schema.t} and
    accumulates every error it finds, so one walk reports every problem rather
    than just the first. The pass owns the kind-discipline,
    attribute-resolution, table-existence, and operator-shape checks enumerated
    by {!Typecheck_error.t}, with one error constructor per check. Two kinds of
    check live elsewhere by design: structural checks each surface's [Lower] can
    make before a schema is in hand (relation-literal attribute names and arity)
    stay there, and checks that depend on runtime values rather than kinds (key
    collisions on insert) happen during evaluation, where execution's
    [Row_writer] words the error for a collision that [Storage.Table.insert]
    reports.

    The walk learns what each operator's input yields from {!Plan_kind}, hands
    an insert's own checks to {!Insert_check}, a new table's to
    {!New_table_check} and a relation literal's to {!Relation_literal_check},
    and reports errors as {!Typecheck_error.t}s, re-exported here as {!error}
    along with {!render} so callers need only this module.

    One check looks at the whole query rather than one operator. The order a
    query's parts run in is the plan's choice, so a query whose outcome would
    depend on it is rejected: it can't read a table it inserts into, use a table
    it drops or indexes, or create a table twice. An insert's own source may
    read the table, since all of it is read before any row is written. The check
    doesn't cover [tables], which may or may not list a table the same query
    creates or drops.

    These are errors, rather than queries with a promised order, because an
    order would constrain every plan for the sake of a few queries. The other
    choice would be for a query's reads never to see its own writes, as in
    PostgreSQL. LMDB can't show a transaction as it was before its latest
    writes, so that would mean holding a query's writes back until its reads are
    done. An error can be given that meaning later without changing any query
    that works.

    The success arm returns the input {!Logical.t} unchanged — the pass
    validates but does not itself produce a typed plan. If a typed logical plan
    replaces the untyped one, the success arm widens to that type. *)

open Dovetail_core

type error = Typecheck_error.t
(** A user-facing typecheck error. {!Typecheck_error.t} lists the constructors,
    one per check. *)

val render : error -> string
(** [render error] is {!Typecheck_error.render}: [error] formatted for a human
    reader, with a lowercase prefix naming what the user wrote. *)

val typecheck : schema:Schema.t -> Logical.t -> (Logical.t, error list) result
(** [typecheck ~schema plan] checks [plan] against [schema] and returns it
    unchanged on success, or an accumulated list of every error found. [schema]
    is a snapshot taken inside the transaction the caller will later use for
    execution, so the table kinds the pass validates against can't shift before
    evaluation. *)
