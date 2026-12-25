(** Streaming, continuation-passing executor for physical plans.

    {!eval_read} and {!eval_write} take a {!Physical.t} tree and a consumer
    continuation. They invoke the continuation with a {!Term.t} carrying
    whatever the plan produced: usually a [Term.Relation_value] whose [value]
    sequence pulls rows lazily from whatever cursors the plan opens, but a
    literal or a [type] yields a scalar, row or kind term instead. The
    continuation runs inside those cursor scopes; once it returns, the cursors
    are torn down and the relation is no longer usable.

    Operators implement their part of the plan by nesting continuations: each
    operator opens its inputs through the sub-plan evaluator this module hands
    it, composes a transformed relation in the innermost callback, and hands the
    result to its own [continue] wrapped as [Term.Relation_value]. Linear chains
    of operators (Full_scan / Filter / Project) stream end-to-end at O(1) memory
    per cursor. A nested loop join or cross product streams its left input, and
    holds all of its right input in memory, because it reads it once per left
    row. A hash join holds one input, its build side, in a hash table, and
    streams the other. A key lookup join streams its outer input, and holds only
    the inner rows that match the current outer row. *)

open Dovetail_core
module Storage := Dovetail_storage
module Plan := Dovetail_plan

val eval_read :
  ?work_counts:Work_counts.t ->
  Storage.Engine.environment ->
  [> `Read ] Storage.Engine.transaction ->
  Plan.Physical.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [eval_read environment transaction plan continue] runs [plan] against the
    database open in [environment], using [transaction] for all reads, and
    invokes [continue] with the resulting term. A relation's [value] sequence
    must be consumed inside [continue]; using it after [continue] returns is
    undefined behaviour.

    The work done is added to [work_counts], if given. Because rows are read
    lazily, that includes work done while [continue] consumes the result.

    [plan] must not write: it must be one that [Logical.required_access] reports
    as [`Read]. A plan holding [Insert], [Create_table], [Create_index] or
    [Drop_table] goes to {!eval_write} instead; reaching one of those here is an
    internal invariant violation ([assert false]).

    [plan] must have passed [Plan.Typecheck]. The operators trust it: an unknown
    table, an unresolved attribute or a wrong-shaped input is a broken invariant
    ([assert false]), not a recoverable error. Raises [Failure] when an
    [only(...)] subquery doesn't give exactly one row, and when storage is found
    to be corrupt. *)

val eval_write :
  ?work_counts:Work_counts.t ->
  Storage.Engine.environment ->
  [ `Read | `Write ] Storage.Engine.transaction ->
  Plan.Physical.t ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [eval_write environment transaction plan continue] runs [plan] like
    {!eval_read}, but in a write transaction, so [plan] may hold [Insert],
    [Create_table], [Create_index] and [Drop_table]. Callers choose between the
    two with [Logical.required_access].

    Fails as {!eval_read} does, and also raises [Failure] on a key collision, or
    a key too long to store, in an [Insert] or a seeded [Create_table], as
    {!Eval_insert.evaluate} and {!Eval_create_table.evaluate} say. A raise
    aborts the write transaction via the standard exception path of
    {!Storage.Engine.with_write_transaction}, so any earlier writes in it are
    discarded: multi-row inserts commit all-or-nothing. *)
