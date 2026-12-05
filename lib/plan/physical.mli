(** Physical relational-algebra IR.

    The physical IR is what {!Eval} executes. Each constructor maps to a
    concrete execution strategy: storage cursors, nested-loop joins, index
    lookups, and so on. The earlier IRs ({!Logical}, {!Ast}) are progressively
    translated down into this one. *)

open Dovetail_core

type t =
  | Create_table of { table_name : string; source : t }
      (** [Create_table { table_name; source }] creates a table named
          [table_name], in the active write transaction: registers its kind in
          the catalog and provisions its storage subDB. [source] yields a
          relation type, giving an empty table of that type, or a relation,
          giving a table of its type seeded with its rows. Typecheck has already
          checked the type's shape, key included. {!kind_of} on the node reports
          a one-row [(created : string)] result -- the source's kind is not the
          node's result kind. *)
  | CrossProduct of { left : t; right : t }
      (** [CrossProduct { left; right }] yields every (left, right) row pair,
          executed as a nested loop with the right side materialised once. The
          result schema is [left]'s fields followed by [right]'s, with
          qualifiers preserved; the [primary_key] is empty. Cross product
          preserves the multiplicity tag, since pairing two rows can only
          duplicate values that the inputs already had. The dedicated [Join]
          operator with multiple strategies (hash, merge) is a future addition.
      *)
  | Drop_table of { table_name : string }
      (** [Drop_table { table_name }] removes [table_name] from the catalog and
          deletes its storage subDB, all in the active write transaction.
          {!kind_of} reports a one-row [(dropped : string)] result. *)
  | Expression of expression
      (** [Expression expression] is a whole query that is an expression, such
          as [1], [1 = 1] or [only(r)]. {!Eval} reads it once, outside any row,
          and hands its value down the pipe as a {!Term.Scalar_value}. Typecheck
          has checked it with no rows in scope, so it holds no column. Sits at a
          plan's root only; {!kind_of} must not be called on it, since the
          operator's result is a scalar value, not a relation. The [Type_op]
          evaluator handles an [Expression] input specially, working out its
          {!Scalar.kind} without reading it. *)
  | Filter of { input : t; predicate : expression }
      (** [Filter { input; predicate }] yields the rows from [input] for which
          [predicate] holds. Kind and multiplicity tag are passed through from
          [input] -- filtering preserves whether the input is a set or a bag. *)
  | FullScan of { table : string }
      (** [FullScan { table }] reads every row of [table] in primary-key order
          via a cursor over the table's storage subDB. *)
  | HashJoin of {
      left : t;
      right : t;
      left_key_column : Row.column_reference;
      right_key_column : Row.column_reference;
    }
      (** [HashJoin { left; right; left_key_column; right_key_column }] yields
          every (left, right) row pair whose values at the two key columns are
          equal. [left_key_column] names a column of [left]'s own fields, and
          [right_key_column] one of [right]'s, never a column of an enclosing
          row. {!Typecheck} has made the two columns the same kind. Kind
          construction matches [NestedLoopJoin]: [left]'s fields followed by
          [right]'s, qualifiers preserved, [primary_key] empty. Rows come out
          in the nested loop's order: each left row's matches, in [right]'s
          order.

          {!Eval} reads [right] into a hash table keyed on [right_key_column],
          then streams [left] and looks up each left row's key, so it
          considers only the pairs whose keys are equal. *)
  | IndexedNestedLoopJoin of {
      outer : t;
      inner_table : string;
      inner_qualifier : string option;
      inner_predicate : expression option;
      outer_key_column : Row.column_reference;
      inner_position : [ `Left | `Right ];
    }
      (** [IndexedNestedLoopJoin { outer; inner_table; inner_qualifier;
           inner_predicate; outer_key_column; inner_position }] streams [outer]
          and probes [inner_table]'s storage subDB once per outer row by the
          value at [outer_key_column], joining on the inner's primary key.
          Per-row cost is O(log |inner|) rather than the O(|inner|) of a plain
          nested-loop join.

          [inner_qualifier], when there is one, replaces the qualifier of the
          inner's fields, as [Requalify] does, both in the join's result and in
          the names [inner_predicate] uses. {!Typecheck} rejects a rename that
          would give two fields the same name.

          [inner_predicate], when there is one, filters the inner: a row the
          probe finds joins only if the predicate holds for it. The predicate's
          names resolve in the inner row alone, then in any enclosing rows,
          never in the outer row. That's why it can't be a [Filter] above the
          join: there, a bare name could be ambiguous, and a name meant for an
          enclosing row could match a column of [outer].

          [outer_key_column] names a column in [outer]'s schema; its per-row
          value is the key passed to [Storage.Table.lookup]. Its kind is
          [Int64], the inner's PK kind, because {!Typecheck} makes the two sides
          of the join's equality agree. An outer row whose probe misses is
          dropped.

          [inner_position] records where the inner sat in the original logical
          [CrossProduct]: [`Left] produces [inner.fields @ outer.fields],
          [`Right] produces [outer.fields @ inner.fields]. The tag exists so the
          indexed rewrite doesn't silently reorder a query's output columns when
          the optimisation flips outer and inner -- optimisations are observable
          in the plan and in performance, not in the result shape.

          The output [primary_key] is [], matching [NestedLoopJoin] and
          [CrossProduct]. *)
  | IndexLookup of { table : string; key : int64 }
      (** [IndexLookup { table; key }] fetches the single row in [table] whose
          primary key equals [key], via [Storage.Table.lookup]. The result is a
          relation with the table's full schema and either zero or one rows.
          Always cheaper than a [FullScan] when the predicate fixes the primary
          key.

          The [key] field is [int64] for now: every primary key in dovetail is a
          single [int64] column at this point. The field widens to
          [Scalar.value] when other key kinds arrive. *)
  | Insert of { table : string; source : t }
      (** [Insert { table; source }] writes [source] to [table], every row of a
          relation or a single row, and yields a one-row relation reporting the
          affected-row count. {!Eval} handles it as a regular case, writing rows
          inside the active write transaction and producing the (insert_count :
          int64) result. *)
  | NestedLoopJoin of { left : t; right : t; predicate : expression }
      (** [NestedLoopJoin { left; right; predicate }] yields every (left, right)
          row pair for which [predicate] holds, executed as a nested loop with
          the right side materialised once and the predicate fused into the
          inner loop. Kind construction matches [CrossProduct]: [left]'s fields
          followed by [right]'s, qualifiers preserved, [primary_key] empty.

          Per-pair work is the same as [Filter (CrossProduct ...)]; the node
          exists so that {!Translate} has a place to emit when it recognises an
          inner join, and so future strategies (indexed nested-loop, hash join,
          merge join) have siblings to slot in next to. *)
  | Project of { input : t; columns : Projection.t }
      (** [Project { input; columns }] yields the rows from [input] narrowed to
          the named [columns], in the order given. The output keeps the input's
          primary key when every key column is among [columns], and has none
          otherwise; see {!Projection.resolve}. *)
  | Relation_literal of { kind : Relation.kind; rows : Scalar.value list list }
      (** [Relation_literal { kind; rows }] yields a relation whose row kind is
          declared up front. Each row in [rows] is a list of values in the order
          of [kind.row_kind]'s fields. The empty form ([rows = []]) is valid
          because the kind is declared directly, not inferred from a first row.
          {!Eval} uses [kind] directly. *)
  | Relation_type_literal of Relation.kind
      (** [Relation_type_literal kind] yields [kind] itself, as a
          {!Term.Relation_kind}, with no storage or cursors. Sits at a plan's
          root only; {!kind_of} has no relation kind to give for it, since its
          result is a type. *)
  | Row_literal of { fields : (Row.column_reference * Scalar.value) list }
      (** [Row_literal { fields }] yields the literal row directly — no storage,
          no cursors. Each entry pairs a column reference (qualified
          [qualifier.name] or bare [name]) with its value. {!Eval} assembles a
          {!Row.t} from [fields] and hands it down the pipe as a
          {!Term.Row_value}; the row's field kinds come from the values' scalar
          kinds, and the qualifiers come from the references. Sits at a plan's
          root only; {!kind_of} must not be called on it, since the operator's
          result is a row value, not a relation. The [Type_op] evaluator handles
          a [Row_literal] input specially, computing the corresponding
          {!Row.kind} directly. *)
  | Row_type_literal of Row.kind
      (** [Row_type_literal row_kind] yields [row_kind] itself, as a
          {!Term.Row_kind}. Like [Relation_type_literal], it sits at a plan's
          root only. *)
  | Tables
      (** [Tables] yields a one-column [(name: string)] relation listing every
          table in the database, in catalog cursor order. {!kind_of} reports the
          static result kind, so [tables | type] falls out of the default
          dispatch in [Eval_type_op.evaluate]. *)
  | Type_op of { input : t }
      (** [Type_op { input }] yields [input]'s relation kind rather than its
          rows. {!Eval} reads the static kind via {!kind_of} without opening any
          cursors. The node sits at the root of a plan only; {!kind_of} must not
          be called on a [Type_op] directly, since the operator's evaluation
          result is a kind, not a relation. *)
  | Requalify of { input : t; qualifier : string }
      (** [Requalify { input; qualifier }] replaces the qualifier of every field
          of [input]'s row kind with [qualifier]. {!Eval} runs the input, builds
          the new kind, and emits the input's rows unchanged under it. Accepts
          either a relation ({!Term.Relation_value}) or a row
          ({!Term.Row_value}) on the input. Two fields that share a bare name
          would collide; {!Typecheck} rejects that, {!kind_of} raises [Failure]
          on it, and evaluation assumes it never happens. *)

and expression = subquery Expression.t
(** An expression in a physical plan, whose subqueries are physical plans. *)

and subquery = { plan : t; runs : runs }
(** A subquery in a physical plan, with how often it needs to run. *)

(** How often a subquery needs to run while the operator holding it runs. *)
and runs =
  | Once
      (** The subquery doesn't use the row its expression is evaluated against,
          so it gives the same answer for every such row and can run once each
          time the operator holding it runs. That's not once per query: an
          operator inside another subquery runs again for each of that
          subquery's runs. *)
  | Once_per_row
      (** The subquery may use the row its expression is evaluated against, so
          it runs again for each row. *)

val kind_of : catalog:(string -> Relation.kind option) -> t -> Relation.kind
(** [kind_of ~catalog plan] returns [plan]'s result kind — the {!Relation.kind}
    {!Eval} would hand its continuation, without opening any cursors or pulling
    any rows.

    [catalog] supplies the kind for the [FullScan] / [IndexLookup] /
    [IndexedNestedLoopJoin] cases that reference a stored table; the other
    operators compute their kind from their inputs alone. Raises [Failure] when
    [catalog] has no kind for a referenced table, or when a [Requalify] or an
    [inner_qualifier] would give two fields the same name.

    [plan] must yield a relation: a [Type_op], a type literal, a row literal, or
    an [Expression] has no relation kind, and asking for one is a broken
    invariant ([assert false]), not a recoverable error.

    Used by the [type] operator's evaluator to report the type of its input
    without materialising the input. *)

val inner_row_kind :
  catalog:(string -> Relation.kind option) ->
  inner_table:string ->
  inner_qualifier:string option ->
  Row.kind
(** [inner_row_kind ~catalog ~inner_table ~inner_qualifier] is the row kind of
    an [IndexedNestedLoopJoin]'s inner rows: [inner_table]'s, with its qualifier
    replaced by [inner_qualifier] if there is one. It's the row an
    [inner_predicate] is evaluated against. Raises [Failure] as {!kind_of} does.
*)

val format : Format.formatter -> t -> unit
(** [format formatter plan] writes [plan] to [formatter] as an indented tree,
    one operator per line, with each operator's inputs indented two spaces
    further than the operator itself. Every operator renders its name followed
    by its distinguishing parameters inside parentheses ([FullScan(table)],
    [Filter(predicate)], [Project(columns)], [IndexLookup(table, key=KEY)],
    [NestedLoopJoin(predicate)], [HashJoin(left_key=..., right_key=...)],
    [IndexedNestedLoopJoin(inner=..., outer_key=..., inner_position=...)], with
    [inner_qualifier=...] and [inner_predicate=...] added when they're set,
    [RelationLiteral(columns=..., rows=N)], [Insert(table)]). [CrossProduct] is
    the only operator that renders bare, because its two children are themselves
    the interesting information. The output is for EXPLAIN-style debug printing
    -- the [--show-physical] flag on the binary is the primary consumer. *)
