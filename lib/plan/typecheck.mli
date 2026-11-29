(** Single home for the kind-discipline and column-resolution checks a query
    must pass before {!Translate} and {!Eval} run.

    {!typecheck} walks a {!Logical.t} against a snapshotted {!Catalog.kind} and
    accumulates every error it finds, so one walk reports every problem rather
    than just the first. The pass owns the kind-discipline, column-resolution,
    catalog-existence, and operator-shape checks enumerated by {!error}, with
    one error constructor per check. Two kinds of check live elsewhere by
    design: structural checks {!Surface_ra.Lower} can make before a catalog is
    in hand (relation-literal field names and arity) stay there, and checks that
    depend on runtime values rather than kinds (primary-key collisions on
    insert, a seeded table's derived kind) stay in {!Eval}.

    The success arm returns the input {!Logical.t} unchanged — the pass
    validates but does not itself produce a typed IR. The shape stays the same
    once a typed Logical IR replaces the untyped one in a later slice; the
    success arm widens to that type then. *)

open Dovetail_core

(** Coarse classification of what a [Logical.t] subtree yields. Used by the
    operator-shape preconditions (the [*_wrong_rung] errors) to describe what
    kind of value an operator's input actually has when it has the wrong one. *)
type rung = Scalar | Row | Relation | Catalog | Kind

(** The variant of user-facing typecheck errors. Each constructor carries the
    structured detail an LSP needs; {!render} produces the user-facing string.
*)
type error =
  | Insert_column_mismatch of {
      table_name : string;
      missing : string list;
      extra : string list;
    }
      (** The source of an [Insert] has a different column set than the target
          table. [missing] names the target's columns absent from the source, in
          target row-order; [extra] names the source's columns absent from the
          target, in source row-order. At least one of the two is non-empty. *)
  | Insert_kind_mismatch of {
      table_name : string;
      column : string;
      expected : Scalar.kind;
      actual : Scalar.kind;
    }
      (** A column of an [Insert]'s source has a scalar kind different from the
          target column with the same name. One error per mismatching column;
          emitted in source row-order. Only fires once [Insert_column_mismatch]
          has not, so [column] is guaranteed to name a column present in both
          source and target. *)
  | Insert_repeated_column of { table_name : string; column : string }
      (** The source of an [Insert] has two columns with the bare name [column],
          such as [users.id] and [orders.id] from a join. Insert matches columns
          by bare name, so it can't tell which one to write. One error per
          repeated name. The column-set and kind checks don't run when this
          fires. *)
  | Unresolved_column of {
      column_reference : Row.column_reference;
      scope : Row.kind list;
      operator : string;
    }
      (** A column reference in an operator's expression or projection does not
          resolve, by {!Row.find_in_scope}, to exactly one field of [scope]: the
          operator's input row kind, followed by any enclosing rows, innermost
          first. Covers unknown columns (no match), ambiguous bare references
          (more than one match across qualifiers), and bare names found only in
          an enclosing row; the renderer distinguishes them by resolving
          [column_reference] against [scope] again. [operator] names the
          user-facing operator the reference appears in (for example
          ["restrict"], ["project"]); the renderer uses it as the error prefix.
      *)
  | Compare_kind_mismatch of {
      operator : string;
      left : Logical.t Expression.t;
      left_kind : Scalar.kind;
      right : Logical.t Expression.t;
      right_kind : Scalar.kind;
    }
      (** The two operands of a [Compare] inside an expression disagree on
          scalar kind. [operator] names the user-facing operator the expression
          appears in (for example ["restrict"]); [left] / [right] are the
          operand sub-expressions, included so the renderer can show them as
          source text, as in
          [restrict: can't compare name (string) with 1 (int64)]. *)
  | Boolean_operand_required of {
      operator : string;
      logical_operator : string;
      operand : Logical.t Expression.t;
      operand_kind : Scalar.kind;
    }
      (** An [And], [Or], or [Not] node carries an operand whose scalar kind is
          not [Bool]. [operator] names the user-facing operator the expression
          appears in (for example ["restrict"]) and becomes the renderer's
          prefix; [logical_operator] is the source word for the offending node
          (["and"], ["or"], or ["not"]) so the renderer can echo it back.
          [operand] is the offending sub-expression, included so the renderer
          can describe it in the source-flavoured wording the legacy
          resolve-time message used. *)
  | Predicate_not_boolean of {
      operator : string;
      expression : Logical.t Expression.t;
      actual_kind : Scalar.kind;
    }
      (** The top expression in a predicate position (today: a [Restrict]'s
          predicate) has a scalar kind other than [Bool]. [operator] names the
          user-facing operator the predicate belongs to and becomes the
          renderer's prefix; [expression] is the whole offending predicate (kept
          for LSP detail even though the renderer does not name it, matching the
          legacy resolve-time message). *)
  | Unknown_table of { operator : string; table_name : string }
      (** A query refers to a table that does not exist in the catalog snapshot.
          [operator] names the user-facing operator the reference appears in
          ([{"scan"}] for a source table, [{"insert"}] for an insert target) and
          becomes the renderer's prefix; [table_name] is the missing table's
          name. *)
  | Drop_table_unknown of { table_name : string }
      (** A [Drop_table] names a table that does not exist in the catalog
          snapshot. *)
  | Create_table_already_exists of { table_name : string }
      (** A [Create_table] names a table that already exists in the catalog
          snapshot. Reported alongside any errors in the new table's kind. *)
  | Projection_duplicate_column of {
      operator : string;
      column_reference : Row.column_reference;
    }
      (** A [Project]'s result has two attributes with the same qualifier and
          name, whether from one attribute listed twice, possibly spelled
          differently, or from a rename onto another attribute. [operator] names
          the user-facing operator (today: always ["project"]) and becomes the
          renderer's prefix; [column_reference] is the repeated result
          attribute, with its qualifier. Emitted once per duplicate beyond the
          first, so an attribute listed three times produces two errors. *)
  | Relation_literal_kind_mismatch of {
      row_index : int;
      column : string;
      expected : Scalar.kind;
      actual : Scalar.kind;
    }
      (** A cell in a [Relation_literal] row has a scalar kind different from
          the declared kind's column at the same position. [row_index] is the
          row's zero-based index in source order; [column] is the column name
          taken from the declared kind. One error per mismatching cell. Lower
          still raises on name-mismatch and missing-/extra-field structural
          problems before this check fires, so [column] always names a real
          declared column. *)
  | Relation_literal_unknown_key_column of { column : string }
      (** A [Relation_literal]'s declared key names [column], which isn't one of
          its declared columns. *)
  | Relation_literal_repeated_key of { key : (string * Scalar.value) list }
      (** Two rows of a [Relation_literal] have the same key: each key column
          paired with the shared value, in key order. One error per repeated key
          value, however many rows share it. Not checked when the key names an
          unknown column. *)
  | Create_table_no_fields of { table_name : string }
      (** The kind a create gives its new table, declared or taken from a seed
          source, has no columns. The user typed a type expression like
          [() | create table foo]; the renderer turns this into
          [create: "foo": column list is empty]. *)
  | Create_table_repeated_column of { table_name : string; column : string }
      (** Two of the new table's columns share the bare name [column], whatever
          their qualifiers, as in a join of two tables that both have an [id].
          The new table qualifies every column with its own name, so they would
          collide. One error per repeated name. *)
  | Create_table_no_key of { table_name : string }
      (** The new table's kind has no key. Either no [Primary_key] refinement is
          present, or one is present but carries an empty column list. *)
  | Create_table_row_type_source of { table_name : string }
      (** A [Create_table]'s source is a row type, which can't carry a key. The
          renderer suggests wrapping it in [[ ]] to make a relation type. *)
  | Create_table_composite_key of { table_name : string; columns : string list }
      (** The new table's key has more than one column, listed in key order.
          Storage keys a table by a single column. *)
  | Create_table_unsupported_key_kind of {
      table_name : string;
      column : string;
      kind : Scalar.kind;
    }
      (** The new table's single key column [column] has a kind other than
          [Int64], the only kind storage can key a table by. *)
  | Create_table_primary_key_unknown_column of {
      table_name : string;
      column : string;
    }
      (** The new table's primary-key refinement names a column that does not
          appear in its field list. [column] is the offending name. One error
          per unknown column, in primary-key order. *)
  | Create_table_primary_key_duplicate_column of {
      table_name : string;
      column : string;
    }
      (** The new table's primary-key refinement names the same column twice.
          [column] is the duplicated name. One error per duplicate occurrence
          beyond the first. *)
  | Tables_input_wrong_rung of { actual : rung }
      (** A [Tables] operator's input is not a catalog. [actual] is the
          best-effort rung classification of the input subtree. The renderer
          turns it into [tables: expected a catalog input, got <actual>], with
          [<actual>] as in "a scalar". *)
  | Requalify_input_wrong_rung of { qualifier : string option; actual : rung }
      (** A [Requalify] operator's input is neither a relation nor a row.
          [qualifier] is the operator's new qualifier, and [actual] is the
          best-effort rung classification of the input subtree. The renderer
          turns it into
          [unqualify: expected a relation or row input, got <actual>] for no
          qualifier, as the old syntax's [unqualify] writes it, and
          [as: "q": ...] for the new syntax's [as q]. *)
  | Requalify_repeated_column of { qualifier : string option; column : string }
      (** A [Requalify] operator's input has two fields with the bare name
          [column], which would collide once both take [qualifier]. Emitted once
          per repeated name, and rendered with the same prefix as
          [Requalify_input_wrong_rung], as in
          [as: "q": two attributes named "id"; project or rename one]. *)
  | Insert_source_wrong_rung of { table_name : string; actual : rung }
      (** An [Insert]'s source is neither a relation nor a row: for example a
          type piped into [insert into]. [actual] is the best-effort rung
          classification of the source subtree. The renderer turns it into
          [insert: into "<table_name>": expected a relation or row input, got
           <actual>]. *)
  | Restrict_input_wrong_rung of { actual : rung }
      (** A [Restrict]'s input is not a relation. The predicate's column checks
          are skipped, since a non-relation input has no columns to check them
          against. The renderer turns it into
          [restrict: expected a relation input, got <actual>]. *)
  | Project_input_wrong_rung of { actual : rung }
      (** A [Project]'s input is not a relation. The column-list checks are
          skipped, as for {!Restrict_input_wrong_rung}. The renderer turns it
          into [project: expected a relation input, got <actual>]. *)
  | Exists_input_wrong_rung of { actual : rung }
      (** An [exists]'s subquery is not a relation. The renderer turns it into
          [exists: expected a relation input, got <actual>]. *)
  | Exists_subquery_writes
      (** An [exists]'s subquery inserts, creates or drops a table. Subqueries
          are read-only, since one runs once per row of its operator's input.
          The renderer turns it into
          [exists: a subquery can't insert, create or drop]. *)
  | Cross_product_input_wrong_rung of { actual : rung }
      (** A [CrossProduct]'s left input is not a relation. Neither surface can
          yet put a non-relation on the right, so only the left is checked. A
          [join] lowers to a [Restrict] over a [CrossProduct], so a non-relation
          piped into [join] reports this error. The renderer turns it into
          [cross: expected a relation input, got <actual>]. *)
  | Cross_product_shared_columns of { columns : string list }
      (** A [CrossProduct]'s two inputs share columns: the same qualifier and
          name on both sides, as in a table crossed with itself. The result
          would have columns no reference could tell apart. [columns] holds each
          shared column formatted as [qualifier.name], in the right input's
          order. The renderer turns it into
          [cross: both sides have "users.id", ...; use `as` to give one side
           another qualifier]. Because a [join] lowers to a [CrossProduct], a
          self-join reports this too. *)
  | Create_table_source_wrong_rung of { table_name : string; actual : rung }
      (** A [Create_table]'s source is neither a relation nor a relation type,
          so it gives no type for the new table. The renderer turns it into
          [create: "<table_name>": expected a relation input, got <actual>]. *)
  | Ordering_operator_on_unordered_kind of {
      operator : string;
      comparison_operator : Expression.comparison_operator;
      kind : Scalar.kind;
    }
      (** A comparison expression uses an ordering operator ([<], [<=], [>],
          [>=]) on a kind without a meaningful order. Today the only unordered
          scalar kind is [Bool]; [kind] carries the operands' shared kind so the
          renderer can name it. Emitted only when the operands' kinds already
          agree, so [Compare_kind_mismatch] never overlaps with this error on
          the same node. *)

val render : error -> string
(** [render error] formats [error] for a human reader, with a lowercase prefix
    naming what the user wrote: the operator, spelled as the user types it (for
    example [insert: ...], [restrict: ...], [cross: ...]), or the kind of
    literal (for example [relation literal: ...]). *)

val typecheck :
  catalog:Catalog.kind -> Logical.t -> (Logical.t, error list) result
(** [typecheck ~catalog plan] checks [plan] against [catalog] and returns it
    unchanged on success, or an accumulated list of every error found. [catalog]
    is a snapshot taken inside the read transaction the caller will later use
    for execution, so the catalog kinds the pass validates against can't shift
    before evaluation. *)
