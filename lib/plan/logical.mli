(** Logical relational-algebra IR.

    The logical IR is the layer between the surface AST and the physical
    operators that {!Eval} executes. Logical operators describe *what* a query
    computes — read these rows, keep these columns, join on this predicate —
    without committing to *how*. {!Translate} lowers logical operators into a
    physical plan that picks an execution strategy.

    Constructor names follow relational-algebra terms (σ → [Restrict], π →
    [Project], × → [CrossProduct]) rather than SQL keywords, leaving room for a
    SQL front end to map its vocabulary onto the same IR. *)

open Dovetail_core

type t =
  | Scan of { table : string }
      (** [Scan { table }] reads every row of [table]. The logical operator
          carries no execution detail; it's the [Translate] layer's job to pick
          between full-scan, index-scan, and so on. *)
  | Restrict of { input : t; predicate : t Expression.t }
      (** [Restrict { input; predicate }] keeps the rows of [input] for which
          [predicate] holds. The constructor name follows the relational-algebra
          term for σ; the executor convention (Filter) takes over once
          {!Translate} has run. *)
  | Project of { input : t; columns : Projection.t }
      (** [Project { input; columns }] narrows [input] to the named [columns],
          in the order given. Mirrors π in the relational algebra. The output
          keeps the input's primary key when every key column is among
          [columns], and has none otherwise; see {!Projection.resolve}. *)
  | CrossProduct of { left : t; right : t }
      (** [CrossProduct { left; right }] is the cartesian product (×) of the two
          inputs: every (left, right) row pair. The result schema is [left]'s
          fields followed by [right]'s, with qualifiers preserved. The output
          [primary_key] is empty: derived relations don't carry PK information
          at this point in the project. *)
  | Relation_literal of { kind : Relation.kind; rows : Scalar.value list list }
      (** [Relation_literal { kind; rows }] is a relation given directly by its
          contents, with the row kind declared up front. Each row in [rows] is a
          list of values in the order of [kind.row_kind]'s fields. The empty
          form ([rows = []]) is valid because the kind is declared directly, not
          inferred from a first row. *)
  | Insert of { table : string; source : t }
      (** [Insert { table; source }] writes [source] to [table], every row of a
          relation or a single row, and yields a one-row relation reporting the
          affected-row count. Insert declares [`Write] in {!required_access},
          which is how the REPL knows to open a write transaction for any plan
          that contains it. *)
  | Requalify of { input : t; qualifier : string option }
      (** [Requalify { input; qualifier }] replaces the qualifier of every field
          of [input]'s row kind with [qualifier]; [None] strips them, leaving
          the bare names. [input] is either a relation (yields a relation with
          the same rows under the new kind) or a row (yields a row under the new
          kind). Two fields that share a bare name would collide, which
          {!Typecheck} reports before the plan runs. *)
  | Type_op of { input : t }
      (** [Type_op { input }] yields [input]'s relation type rather than its
          rows. {!Eval} reads the static {!Relation.kind} via
          {!Physical.kind_of} without opening any cursors. The node sits at the
          root of a pipeline only — [Lower] rejects a nested
          [Type_op { input = Type_op _ }] with a user-facing error.
          {!required_access} recurses into [input], so a [Type_op] over a
          read-only sub-plan stays read-only. *)
  | Expression of t Expression.t
      (** [Expression expression] is a whole query that is an expression, such
          as [1], [1 = 1] or [only(r)], yielding the expression's value.
          {!Typecheck} checks it with no rows in scope, so a name in it is an
          unknown attribute. Sits at a pipeline's root only; the relational
          operators (Restrict, Project, …) expect relation-typed inputs, so a
          scalar source flows through rungs that match it (currently only
          [Type_op]). Reports [`Read] from {!required_access}, as [Restrict]
          does whatever its predicate's subqueries need: {!Typecheck} rejects a
          subquery that writes. *)
  | Drop_table of { table_name : string }
      (** [Drop_table { table_name }] removes [table_name] from the catalog and
          its storage. A leaf operator with no input. Reports [`Write] from
          {!required_access}. Yields a one-row relation
          [(dropped: string) { (dropped = table_name) }]. *)
  | Create_table of { table_name : string; source : t }
      (** [Create_table { table_name; source }] creates a table named
          [table_name]. [source] yields either a relation type, which creates an
          empty table of that type, or a relation, which creates a table of its
          type seeded with its rows in the same write transaction. Either way
          typecheck works out and checks the new table's type before anything
          runs. Reports [`Write] from {!required_access} (and recurses into
          [source]'s access). Yields a one-row relation
          [(created: string) { (created = table_name) }]. *)
  | Row_literal of { fields : (Row.column_reference * Scalar.value) list }
      (** [Row_literal { fields }] is a pipeline whose source is a literal row,
          with no scan or storage involved. [fields] carries the row's bindings
          in source order; each entry pairs a column reference (qualified
          [qualifier.name] or bare [name]) with its value. The parser rejects
          duplicate qualified-name pairs, so the list is unique. Sits at a
          pipeline's root only; the row's kind is derived eagerly from the
          values' scalar kinds and the references' qualifiers. Reports [`Read]
          from {!required_access}. *)
  | Relation_type_literal of Relation.kind
      (** [Relation_type_literal kind] is a pipeline whose source is the
          relation type [kind] itself, written as a literal, so it yields a type
          rather than rows. A leaf with no storage involved. Reports [`Read]
          from {!required_access}. *)
  | Row_type_literal of Row.kind
      (** [Row_type_literal row_kind] is a pipeline whose source is the row type
          [row_kind] itself, written as a literal. Like [Relation_type_literal],
          a leaf that yields a type. *)
  | Catalog_source
      (** [Catalog_source] yields the database's catalog: every table's name
          paired with a relation carrying its rows. A nullary leaf source.
          {!Eval} reads the catalog under the active read transaction, opens a
          per-table cursor lazily for each entry, and hands the assembled
          {!Dovetail_core.Catalog.value} down the pipe as a
          {!Dovetail_core.Term.Catalog_value}. Reports [`Read] from
          {!required_access}. *)
  | Tables of { input : t }
      (** [Tables { input }] takes a catalog value on the left and yields a
          one-column [(name: string)] relation -- one row per table in [input],
          in catalog cursor order. {!required_access} passes through to
          [input]'s access; a [Catalog_source] input keeps the plan read-only.
          {!Eval} raises a user-facing [Failure] if [input] is not a catalog. *)

val required_access : t -> [ `Read | `Write ]
(** [required_access plan] walks [plan] and returns the strongest transaction
    permission any operator in the tree needs. The REPL uses the result to
    choose between {!Dovetail_storage.Engine.with_read_transaction} and
    {!Dovetail_storage.Engine.with_write_transaction} before translation, so a
    read-only query isn't unnecessarily serialised against LMDB's writer lock.
*)

val format : Format.formatter -> t -> unit
(** [format formatter plan] writes [plan] to [formatter] as an indented tree,
    one operator per line, with each operator's inputs indented two spaces
    further than the operator itself. Operators render their name followed by
    their distinguishing parameters in parentheses ([Scan(table)],
    [Restrict(predicate)], [Project(columns)],
    [RelationLiteral(columns=..., rows=N)], [Insert(table)]); [CrossProduct]
    renders bare for the same reason its physical counterpart does. The output
    is for EXPLAIN-style debug printing -- the [--show-logical] flag on the
    binary is the primary consumer. *)
