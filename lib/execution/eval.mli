(** Streaming, continuation-passing executor for the physical IR.

    {!eval_read} and {!eval_write} take a {!Physical.t} tree and a consumer
    continuation. They invoke the continuation with a {!Term.t} carrying
    whatever the plan produced — today, always a [Term.Relation_value] whose
    [value] sequence pulls rows lazily from whatever cursors the plan opens. The
    continuation runs inside those cursor scopes; once it returns, the cursors
    are torn down and the relation is no longer usable.

    Operators implement their part of the pipeline by nesting continuations:
    each operator opens its inputs through the recursor this module hands it,
    composes a transformed relation in the innermost callback, and hands the
    result to its own [continue] wrapped as [Term.Relation_value]. Linear
    pipelines (FullScan / Filter / Project) stream end-to-end at O(1) memory per
    cursor; joins still materialise their right input because the outer loop
    re-iterates it. *)

open Dovetail_core
module Storage := Dovetail_storage
module Plan := Dovetail_plan

val eval_read :
  Storage.Engine.environment ->
  [> `Read ] Storage.Engine.transaction ->
  Plan.Physical.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [eval_read environment transaction plan continue] runs [plan] against the
    database open in [environment], using [transaction] for all reads, and
    invokes [continue] with the resulting term. For every operator in the IR
    today the term is a [Term.Relation_value]; the [Term.t] envelope is in place
    so the executor can later return non-relation results (e.g. relation types
    from a [type] operator) without another signature change. The relation's
    [value] sequence, when present, must be consumed inside [continue]; using it
    after [continue] returns is undefined behaviour.

    [plan] must not write: it must be one that [Logical.required_access] reports
    as [`Read]. A plan holding [Insert], [Create_table] or [Drop_table] goes to
    {!eval_write} instead; reaching one of those here is an internal invariant
    violation ([assert false]).

    Raises [Failure] if [plan] references a table the catalog has no schema for,
    if a column reference cannot be resolved, or on any other plan-shape or
    schema mismatch surfaced by the operators. Errors are raised eagerly where
    possible (e.g. predicate resolution runs before any rows are pulled), so
    most failure modes surface before [continue] is called. *)

val eval_write :
  Storage.Engine.environment ->
  [ `Read | `Write ] Storage.Engine.transaction ->
  Plan.Physical.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [eval_write environment transaction plan continue] runs [plan] like
    {!eval_read}, but in a write transaction, so [plan] may hold [Insert],
    [Create_table] and [Drop_table]. Callers choose between the two with
    [Logical.required_access].

    Fails as {!eval_read} does, and also on a primary-key collision in an
    [Insert] or a name collision in a [Create_table]. A raise aborts the write
    transaction via the standard exception path of
    {!Storage.Engine.with_write_transaction}, so any earlier writes in it are
    discarded: multi-row inserts commit all-or-nothing. *)
