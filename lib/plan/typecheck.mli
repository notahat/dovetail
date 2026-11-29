(** Single home for the kind-discipline and column-resolution checks a query
    must pass before {!Translate} and {!Eval} run.

    {!typecheck} walks a {!Logical.t} against a snapshotted {!Catalog.kind} and
    accumulates every error it finds, so one walk reports every problem rather
    than just the first. The pass owns the kind-discipline, column-resolution,
    catalog-existence, and operator-shape checks enumerated by
    {!Typecheck_error.t}, with one error constructor per check. Two kinds of
    check live elsewhere by design: structural checks each surface's [Lower] can
    make before a catalog is in hand (relation-literal field names and arity)
    stay there, and checks that depend on runtime values rather than kinds
    (primary-key collisions on insert) stay in {!Eval}.

    The walk learns what each operator's input yields from {!Plan_kind}, hands
    an insert's own checks to {!Insert_check} and the checks on a declared
    relation kind to {!Relation_kind_check}, and reports errors as
    {!Typecheck_error.t}s, re-exported here as {!error} along with {!render} so
    callers need only this module.

    The success arm returns the input {!Logical.t} unchanged — the pass
    validates but does not itself produce a typed IR. If a typed Logical IR
    replaces the untyped one, the success arm widens to that type. *)

open Dovetail_core

(** What a [Logical.t] subtree yields, as the [*_wrong_rung] errors report it;
    see {!Plan_kind.rung}. *)
type rung = Plan_kind.rung = Scalar | Row | Relation | Catalog | Kind

type error = Typecheck_error.t
(** A user-facing typecheck error. {!Typecheck_error.t} lists the constructors,
    one per check. *)

val render : error -> string
(** [render error] is {!Typecheck_error.render}: [error] formatted for a human
    reader, with a lowercase prefix naming what the user wrote. *)

val typecheck :
  catalog:Catalog.kind -> Logical.t -> (Logical.t, error list) result
(** [typecheck ~catalog plan] checks [plan] against [catalog] and returns it
    unchanged on success, or an accumulated list of every error found. [catalog]
    is a snapshot taken inside the read transaction the caller will later use
    for execution, so the catalog kinds the pass validates against can't shift
    before evaluation. *)
