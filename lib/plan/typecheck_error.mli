(** The errors {!Typecheck} reports, and how they read to a user.

    Each constructor is one check that a query can fail, carrying the structured
    detail an LSP needs; {!render} turns one into the user-facing string. This
    module only describes and renders errors: deciding which errors a plan has
    is {!Typecheck}'s job, and {!Typecheck} re-exports [t] as
    {!Typecheck.error}. *)

open Dovetail_core

type t =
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
  | Insert_unexpected_none of {
      table_name : string;
      column : string;
      expected : Scalar.kind;
    }
      (** A row literal inserted into [table_name] gives [none] for [column],
          whose kind [expected] isn't optional. *)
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
  | Compare_present_with_none of {
      operator : string;
      expression : Logical.t Expression.t;
      kind : Scalar.kind;
    }
      (** [expression], of a kind [kind] that isn't optional, is compared with
          [none], or looked for with [none] by [in]. The answer would always be
          false, so it's a mistake. *)
  | None_needs_a_type of { operator : string }
      (** A [none] appears where nothing gives it a kind: compared with another
          [none], used as a predicate or a [not], [and] or [or] operand, or as a
          whole query. [operator] names where, as for other expression errors.
      *)
  | Default_for_present_value of {
      operator : string;
      value : Logical.t Expression.t;
      kind : Scalar.kind;
    }
      (** [value ?? default], where [value]'s kind [kind] isn't optional, so the
          default would never be used. *)
  | Default_for_none of { operator : string }
      (** [none ?? default]: the default would always be used, so the [??] is a
          mistake. *)
  | Default_kind_mismatch of {
      operator : string;
      value : Logical.t Expression.t;
      value_kind : Scalar.kind;
      default : Logical.t Expression.t;
      default_kind : Scalar.kind;
    }
      (** [value ?? default], where [default]'s kind doesn't fit [value]'s
          optional kind: it must be the same kind, or that kind made optional.
      *)
  | Row_literal_none_needs_a_type of { column : string }
      (** A row literal gives [none] for [column] somewhere other than the
          source of an insert, the only place that gives it a kind. *)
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
          can describe it in terms of what the user wrote. *)
  | Predicate_not_boolean of {
      operator : string;
      expression : Logical.t Expression.t;
      actual_kind : Scalar.kind;
    }
      (** The top expression in a predicate position (currently only a
          [Restrict]'s predicate) has a scalar kind other than [Bool].
          [operator] names the user-facing operator the predicate belongs to and
          becomes the renderer's prefix; [expression] is the whole offending
          predicate, kept for tools that want the detail even though the
          renderer does not name it. *)
  | Scan_unknown_table of { operator : string; table_name : string }
      (** A query reads from a table that does not exist in the catalog
          snapshot. [operator] is the scan's [written_as] and becomes the
          renderer's prefix: [<operator>: unknown table "<table_name>"]. *)
  | Insert_unknown_table of { table_name : string }
      (** An insert targets a table that does not exist in the catalog snapshot.
      *)
  | Drop_table_unknown of { table_name : string }
      (** A [Drop_table] names a table that does not exist in the catalog
          snapshot. *)
  | Create_table_already_exists of { table_name : string }
      (** A [Create_table] names a table that already exists in the catalog
          snapshot. Reported alongside any errors in the new table's kind. *)
  | Projection_repeated_column of {
      operator : string;
      column_reference : Row.column_reference;
    }
      (** A [Project]'s result has two attributes with the same qualifier and
          name, whether from one attribute listed twice, possibly spelled
          differently, or from a rename onto another attribute. [operator] is
          the project's [written_as] and becomes the renderer's prefix;
          [column_reference] is the repeated result attribute, with its
          qualifier. Emitted once per duplicate beyond the first, so an
          attribute listed three times produces two errors. *)
  | Projection_unmatched_qualifier of { operator : string; qualifier : string }
      (** A [Project] asks for every attribute with [qualifier], as SQL's
          [users.*] does, and its input has none. [operator] is the project's
          [written_as]. The renderer turns it into
          [<operator>: <qualifier>.* matches no attribute]. *)
  | Relation_literal_unexpected_none of {
      row_index : int;
      column : string;
      expected : Scalar.kind;
    }
      (** A cell in a [Relation_literal] row is [none], but its column's kind
          [expected] isn't optional. [row_index] is zero-based, as for
          [Relation_literal_kind_mismatch]. *)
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
  | Relation_literal_repeated_key of {
      key : (Row.column_reference * Scalar.value) list;
    }
      (** Two rows of a [Relation_literal] have the same key: each key column
          paired with the shared value, in key order. One error per repeated key
          value, however many rows share it. Not checked when the key names an
          unknown column. *)
  | Create_table_no_fields of { table_name : string }
      (** The kind a create gives its new table, declared or taken from a seed
          source, has no columns. The user typed a type expression like
          [() | create table foo]; the renderer turns this into
          [create: "foo": attribute list is empty]. *)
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
          [Int64], the only kind storage can key a table by. An optional kind is
          reported as {!Create_table_optional_key} instead. *)
  | Create_table_optional_key of {
      table_name : string;
      column : string;
      kind : Scalar.kind;
    }
      (** The new table's key column [column] has the optional kind [kind].
          Storage can't key a row by a value that may be missing. *)
  | Create_table_unknown_key_column of { table_name : string; column : string }
      (** The new table's primary-key refinement names a column that does not
          appear in its field list. [column] is the offending name. One error
          per unknown column, in primary-key order. *)
  | Create_table_repeated_key_column of { table_name : string; column : string }
      (** The new table's primary-key refinement names the same column twice.
          [column] is the duplicated name. One error per duplicate occurrence
          beyond the first. *)
  | Requalify_input_wrong_rung of {
      qualifier : string;
      actual : Plan_kind.rung;
    }
      (** A [Requalify] operator's input is neither a relation nor a row.
          [qualifier] is the operator's new qualifier, and [actual] is the
          best-effort rung classification of the input subtree. The renderer
          turns it into [as: "q": expected a relation or row, got <actual>],
          naming the [as q] the user wrote. *)
  | Requalify_repeated_column of { qualifier : string; column : string }
      (** A [Requalify] operator's input has two fields with the bare name
          [column], which would collide once both take [qualifier]. Emitted once
          per repeated name, and rendered with the same prefix as
          [Requalify_input_wrong_rung], as in
          [as: "q": two attributes named "id"; project or rename one]. *)
  | Insert_source_wrong_rung of { table_name : string; actual : Plan_kind.rung }
      (** An [Insert]'s source is neither a relation nor a row: for example a
          type piped into [insert into]. [actual] is the best-effort rung
          classification of the source subtree. The renderer turns it into
          [insert: into "<table_name>": expected a relation or row, got
           <actual>]. *)
  | Restrict_input_wrong_rung of { operator : string; actual : Plan_kind.rung }
      (** A [Restrict]'s input is not a relation. [operator] is the restrict's
          [written_as]. The predicate's column checks are skipped, since a
          non-relation input has no columns to check them against. The renderer
          turns it into [<operator>: expected a relation, got <actual>]. For a
          row, it adds a hint to wrap it in [[ ]], as it does for every error
          below that expects a relation. *)
  | Project_input_wrong_rung of { operator : string; actual : Plan_kind.rung }
      (** A [Project]'s input is not a relation. [operator] is the project's
          [written_as]. The column-list checks are skipped, as for
          {!Restrict_input_wrong_rung}. The renderer turns it into
          [<operator>: expected a relation, got <actual>]. *)
  | Subquery_wrong_rung of { function_name : string; actual : Plan_kind.rung }
      (** A subquery is not a relation. [function_name] is the function that
          holds it, such as [exists]. The renderer turns it into
          [<function_name>: expected a relation, got <actual>]. *)
  | Subquery_writes of { function_name : string }
      (** A subquery inserts, creates or drops a table. Subqueries are
          read-only, since one may run once per row of its operator's input, and
          how often it runs mustn't change the result. [function_name] is the
          function that holds it, such as [exists]. The renderer turns it into
          [<function_name>: a subquery can't insert, create or drop]. *)
  | Subquery_attribute_count of { function_name : string; count : int }
      (** A subquery that must give one value per row, such as an [in]'s, has
          [count] attributes rather than one. [function_name] is the function
          that holds it. Checked only when the subquery has no errors of its
          own. The renderer turns it into
          [<function_name>: expected a subquery with one attribute, got <count>].
      *)
  | In_kind_mismatch of {
      value : Logical.t Expression.t;
      value_kind : Scalar.kind;
      attribute : string;
      attribute_kind : Scalar.kind;
    }
      (** An [in]'s [value] has a different kind from the subquery's single
          attribute, named [attribute]. The renderer turns it into
          [in: can't look for <value> (<value_kind>) among <attribute>
           (<attribute_kind>)]. *)
  | Cross_product_input_wrong_rung of {
      operator : string;
      actual : Plan_kind.rung;
    }
      (** One of a [CrossProduct]'s inputs is not a relation. [operator] is the
          cross product's [written_as]. Emitted once per such input, left first.
          A [join] lowers to a [Restrict] over a [CrossProduct], so a
          non-relation piped into [join] reports this error. The renderer turns
          it into [<operator>: expected a relation, got <actual>]. *)
  | Cross_product_shared_columns of { operator : string; columns : string list }
      (** A [CrossProduct]'s two inputs share columns: the same qualifier and
          name on both sides, as in a table crossed with itself. The result
          would have columns no reference could tell apart. [operator] is the
          cross product's [written_as]. [columns] holds each shared column
          formatted as [qualifier.name], in the right input's order. The
          renderer turns it into
          [<operator>: both sides have "users.id", ...; use `as` to give one
           side another qualifier]. Because a [join] lowers to a [CrossProduct],
          a self-join reports this too. *)
  | Create_table_source_wrong_rung of {
      table_name : string;
      actual : Plan_kind.rung;
    }
      (** A [Create_table]'s source is neither a relation nor a relation type,
          so it gives no type for the new table. The renderer turns it into
          [create: "<table_name>": expected a relation, got <actual>]. *)
  | Ordering_operator_on_unordered_kind of {
      operator : string;
      comparison_operator : Expression.comparison_operator;
      kind : Scalar.kind;
    }
      (** A comparison expression uses an ordering operator ([<], [<=], [>],
          [>=]) on a kind without a meaningful order: [Bool] or any optional
          kind. [kind] carries the first such operand's kind so the renderer can
          name it, and for an optional kind suggest a default with [??]. Emitted
          only when the operands' kinds already agree, so
          [Compare_kind_mismatch] never overlaps with this error on the same
          node. *)

val render : t -> string
(** [render error] formats [error] for a human reader, with a lowercase prefix
    naming what the user wrote: the operator, spelled as the user types it (for
    example [insert: ...], [restrict: ...], [cross: ...]), or the kind of
    literal (for example [relation literal: ...]). *)
