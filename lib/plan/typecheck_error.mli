(** The errors {!Typecheck} reports, and how they read to a user.

    Each constructor is one check that a query can fail, carrying what went
    wrong as data rather than text, so tests can check an error without matching
    its message; {!render} turns one into the user-facing string. This module
    only describes and renders errors: deciding which errors a plan has is
    {!Typecheck}'s job, and {!Typecheck} re-exports [t] as {!Typecheck.error}.

    A constructor's [written_as] is how the user wrote the operator or function
    the error is about, such as [where] for a restrict, as {!Logical}'s nodes
    carry it. The renderer puts it first, as the error's prefix.

    Repeated attributes are worded two ways on purpose.
    [attribute "x" appears twice] means one attribute, qualifier and name alike,
    came up twice, as when a project lists it twice.
    [two attributes named "x"; project or rename one] means two different
    attributes share a bare name, as after a join, where an insert, a create or
    an [as] would make them collide. *)

open Dovetail_core

type t =
  | Insert_attribute_mismatch of {
      table_name : string;
      missing : string list;
      extra : string list;
    }
      (** The source of an [Insert] has a different attribute set than the
          target table. [missing] names the target's attributes absent from the
          source, in target row-order, leaving out one the table generates;
          [extra] names the source's attributes absent from the target, in
          source row-order. At least one of the two is non-empty. Renders as
          [insert: into "<table_name>": missing attribute(s): "a", "b"; unknown
           attribute(s): "c"], with either half left out when its list is empty.
      *)
  | Insert_kind_mismatch of {
      table_name : string;
      attribute_name : string;
      expected : Scalar.kind;
      actual : Scalar.kind;
    }
      (** An attribute of an [Insert]'s source has a scalar kind different from
          the target attribute with the same name. One error per mismatching
          attribute; emitted in source row-order. Only fires once
          [Insert_attribute_mismatch] has not, so [attribute_name] is guaranteed
          to name an attribute present in both source and target. Renders as
          [insert: into "<table_name>": attribute "<attribute_name>" expects
           <expected>, got <actual>]. *)
  | Insert_unexpected_none of {
      table_name : string;
      attribute_name : string;
      expected : Scalar.kind;
    }
      (** A row literal inserted into [table_name] gives [none] for
          [attribute_name], whose kind [expected] isn't optional. Renders as
          [insert: into "<table_name>": attribute "<attribute_name>" expects
           <expected>, got `none`]. *)
  | Insert_repeated_attribute of {
      table_name : string;
      attribute_name : string;
    }
      (** The source of an [Insert] has two attributes with the bare name
          [attribute_name], such as [users.id] and [orders.id] from a join.
          Insert matches attributes by bare name, so it can't tell which one to
          write. One error per repeated name. The attribute-set and kind checks
          don't run when this fires. Renders as
          [insert: into "<table_name>": two attributes named "<attribute_name>";
           project or rename one]. *)
  | Unresolved_attribute of {
      attribute_reference : Row.attribute_reference;
      scope : Row.kind list;
      written_as : string;
    }
      (** An attribute reference in an operator's expression or projection does
          not resolve, by {!Row.find_in_scope}, to exactly one attribute of
          [scope]: the operator's input row kind, followed by any enclosing
          rows, innermost first. Covers unknown attributes (no match), ambiguous
          bare references (more than one match across qualifiers), and bare
          names found only in an enclosing row; the renderer distinguishes them
          by resolving [attribute_reference] against [scope] again. [written_as]
          names the user-facing operator the reference appears in (for example
          ["restrict"], ["project"]). Renders as [<written_as>: <detail>], with
          {!Row.find_in_scope}'s message as the detail, such as
          [unknown attribute "x"]. *)
  | Compare_present_with_none of {
      written_as : string;
      expression : Logical.t Expression.t;
      kind : Scalar.kind;
    }
      (** [expression], of a kind [kind] that isn't optional, is compared with
          [none], or looked for with [none] by [in]. The answer would always be
          false, so it's a mistake. Renders as
          [<written_as>: `<expression>` is <kind>, which is never `none`, so
           comparing it with `none` is always false]. *)
  | None_needs_a_type of { written_as : string }
      (** A [none] appears where nothing gives it a kind: compared with another
          [none], used as a predicate or a [not], [and] or [or] operand, or as a
          whole query. [written_as] names where, as for other expression errors.
          Renders as
          [<written_as>: `none` has no type here; compare it with an optional
           attribute, or insert it into one]. *)
  | Default_for_present_value of {
      written_as : string;
      value : Logical.t Expression.t;
      kind : Scalar.kind;
    }
      (** [value ?? default], where [value]'s kind [kind] isn't optional, so the
          default would never be used. Renders as
          [<written_as>: `<value>` is <kind>, which is never `none`, so its
           default is never used]. *)
  | Default_for_none of { written_as : string }
      (** [none ?? default]: the default would always be used, so the [??] is a
          mistake. Renders as
          [<written_as>: the left side of `??` is `none`, so the default is
           always used; write the default on its own]. *)
  | Default_kind_mismatch of {
      written_as : string;
      value : Logical.t Expression.t;
      value_kind : Scalar.kind;
      default : Logical.t Expression.t;
      default_kind : Scalar.kind;
    }
      (** [value ?? default], where [default]'s kind doesn't fit [value]'s
          optional kind: it must be the same kind, or that kind made optional.
          Renders as
          [<written_as>: can't use `<default>` (<default_kind>) as a default for
           `<value>` (<value_kind>)]. *)
  | Row_literal_none_needs_a_type of { attribute_name : string }
      (** A row literal gives [none] for [attribute_name] somewhere other than
          the source of an insert, the only place that gives it a kind. Renders
          as
          [row literal: "<attribute_name>" is `none`, which has no type here; a
           row literal gives `none` a type only when it's inserted into a table].
      *)
  | Compare_kind_mismatch of {
      written_as : string;
      left : Logical.t Expression.t;
      left_kind : Scalar.kind;
      right : Logical.t Expression.t;
      right_kind : Scalar.kind;
    }
      (** The two operands of a [Compare] inside an expression disagree on
          scalar kind. [written_as] names the user-facing operator the
          expression appears in (for example ["restrict"]); [left] / [right] are
          the operand sub-expressions, included so the renderer can show them as
          source text, as in
          [restrict: can't compare `name` (string) with `1` (int64)]. *)
  | Boolean_operand_required of {
      written_as : string;
      logical_operator : string;
      operand : Logical.t Expression.t;
      operand_kind : Scalar.kind;
    }
      (** An [And], [Or], or [Not] node carries an operand whose scalar kind is
          not [Bool]. [written_as] names the user-facing operator the expression
          appears in (for example ["restrict"]) and becomes the renderer's
          prefix; [logical_operator] is the source word for the offending node
          (["and"], ["or"], or ["not"]) so the renderer can echo it back.
          [operand] is the offending sub-expression, included so the renderer
          can describe it in terms of what the user wrote. Renders as
          [<written_as>: `and` requires bool operands: <operand> is <kind>]
          ([not] says [a bool operand]), with [; give a default with `??` first]
          after an optional kind. *)
  | Predicate_not_boolean of {
      written_as : string;
      expression : Logical.t Expression.t;
      actual_kind : Scalar.kind;
    }
      (** The top expression in a predicate position (currently only a
          [Restrict]'s predicate) has a scalar kind other than [Bool].
          [written_as] names the user-facing operator the predicate belongs to
          and becomes the renderer's prefix; [expression] is the whole offending
          predicate. Renders as
          [<written_as>: expected a bool, got `<expression>` (<kind>)], with
          [; give a default with `??` first] after an optional kind. *)
  | Scan_unknown_table of { written_as : string; table_name : string }
      (** A query reads from a table that does not exist in the schema.
          [written_as] comes from the scan and becomes the renderer's prefix:
          [<written_as>: unknown table "<table_name>"]. *)
  | Insert_unknown_table of { table_name : string }
      (** An insert targets a table that does not exist in the schema. Renders
          as [insert: into "<table_name>": unknown table]. *)
  | Insert_table_read_elsewhere of { table_name : string }
      (** A query inserts into [table_name] and also reads it outside that
          insert's own source. Whether the read would see the new rows depends
          on the plan chosen, so it's rejected. The insert's source may read the
          table, since all of it is read before any row is written. Renders as
          [insert: into "<table_name>": the rest of the query can't read
           "<table_name>"]. *)
  | Drop_table_unknown_table of { table_name : string }
      (** A [Drop_table] names a table that does not exist in the schema.
          Renders as [drop: "<table_name>": unknown table]. *)
  | Drop_table_used_elsewhere of { table_name : string }
      (** A query drops [table_name] and also reads it, inserts into it or drops
          it again. Whether the table is still there for the other use depends
          on the plan chosen, so it's rejected. Renders as
          [drop: "<table_name>": the rest of the query can't use "<table_name>"].
      *)
  | Create_table_already_exists of { table_name : string }
      (** A [Create_table] names a table that already exists in the schema.
          Reported alongside any errors in the new table's kind. Renders as
          [create: "<table_name>": table already exists]. *)
  | Create_table_used_elsewhere of { table_name : string }
      (** A query creates [table_name] twice. Any other use of a table the query
          creates is an unknown table, since the schema doesn't have it yet.
          Renders as
          [create: "<table_name>": the rest of the query can't use
           "<table_name>"]. *)
  | Projection_repeated_attribute of {
      written_as : string;
      attribute_reference : Row.attribute_reference;
    }
      (** A [Project]'s result has two attributes with the same qualifier and
          name, whether from one attribute listed twice, possibly spelled
          differently, or from a rename onto another attribute. [written_as]
          comes from the project and becomes the renderer's prefix;
          [attribute_reference] is the repeated result attribute, with its
          qualifier. Emitted once per duplicate beyond the first, so an
          attribute listed three times produces two errors. Renders as
          [<written_as>: attribute "<attribute_reference>" appears twice]. *)
  | Projection_unmatched_qualifier of {
      written_as : string;
      qualifier : string;
    }
      (** A [Project] asks for every attribute with [qualifier], as SQL's
          [users.*] does, and its input has none. [written_as] comes from the
          project. The renderer turns it into
          [<written_as>: `<qualifier>.*` matches no attribute]. *)
  | Relation_literal_unexpected_none of {
      row_index : int;
      attribute_name : string;
      expected : Scalar.kind;
    }
      (** A cell in a [Relation_literal] row is [none], but its attribute's kind
          [expected] isn't optional. [row_index] is zero-based, as for
          [Relation_literal_kind_mismatch]. Renders as
          [relation literal: row <row_index>: attribute "<attribute_name>"
           expects <expected>, got `none`]. *)
  | Relation_literal_kind_mismatch of {
      row_index : int;
      attribute_name : string;
      expected : Scalar.kind;
      actual : Scalar.kind;
    }
      (** A cell in a [Relation_literal] row has a scalar kind different from
          the declared kind's attribute at the same position. [row_index] is the
          row's zero-based index in source order; [attribute_name] is the
          attribute name taken from the declared kind. One error per mismatching
          cell. Lower still raises on name-mismatch and missing-/extra-attribute
          structural problems before this check fires, so [attribute_name]
          always names a real declared attribute. Renders as
          [relation literal: row <row_index>: attribute "<attribute_name>"
           expects <expected>, got <actual>]. *)
  | Relation_literal_unknown_key_attribute of { attribute_name : string }
      (** A [Relation_literal]'s declared key names [attribute_name], which
          isn't one of its declared attributes. Renders as
          [relation literal: unknown key attribute "<attribute_name>"]. *)
  | Relation_literal_repeated_key of {
      key : (Row.attribute_reference * Scalar.value) list;
    }
      (** Two rows of a [Relation_literal] have the same key: each key attribute
          paired with the shared value, in key order. One error per repeated key
          value, however many rows share it. Not checked when the key names an
          unknown attribute. Renders as
          [relation literal: more than one row has id = 1]. *)
  | Create_table_no_attributes of { table_name : string }
      (** The kind a create gives its new table, declared or taken from a seed
          source, has no attributes. RA's syntax can't write an empty heading,
          so only a plan built directly reaches this today. Renders as
          [create: "foo": attribute list is empty]. *)
  | Create_table_repeated_attribute of {
      table_name : string;
      attribute_name : string;
    }
      (** Two of the new table's attributes share the bare name
          [attribute_name], whatever their qualifiers, as in a join of two
          tables that both have an [id]. The new table qualifies every attribute
          with its own name, so they would collide. One error per repeated name.
          Renders as
          [create: "<table_name>": two attributes named "<attribute_name>";
           project or rename one]. *)
  | Create_table_no_key of { table_name : string }
      (** The new table's kind has no key. Either no [Key] refinement is
          present, or one is present but carries an empty attribute list.
          Renders as
          [create: "<table_name>": the type has no key; mark one attribute
           `key`]. *)
  | Create_table_row_type_source of { table_name : string }
      (** A [Create_table]'s source is a row type, which can't carry a key.
          Renders as
          [create: "<table_name>": expected a relation type, got a row type;
           wrap it in `[ ]`]. *)
  | Create_table_composite_key of {
      table_name : string;
      attribute_names : string list;
    }
      (** The new table's key has more than one attribute, listed in key order.
          Storage keys a table by a single attribute. Renders as
          [create: "<table_name>": the key is "a", "b"; only a key of one
           attribute is supported]. *)
  | Create_table_unsupported_key_kind of {
      table_name : string;
      attribute_name : string;
      kind : Scalar.kind;
    }
      (** The new table's single key attribute [attribute_name] has a kind other
          than [Int64] or [Uuid], the only kinds storage can key a table by. An
          optional kind is reported as {!Create_table_optional_key} instead.
          Renders as
          [create: "<table_name>": key "<attribute_name>" is <kind>; only an
           int64 or uuid key is supported]. *)
  | Create_table_optional_key of {
      table_name : string;
      attribute_name : string;
      kind : Scalar.kind;
    }
      (** The new table's key attribute [attribute_name] has the optional kind
          [kind]. Storage can't key a row by a value that may be missing.
          Renders as
          [create: "<table_name>": key "<attribute_name>" is <kind>; a stored
           key can't be optional]. *)
  | Create_table_unknown_key_attribute of {
      table_name : string;
      attribute_name : string;
    }
      (** The new table's key refinement names an attribute that does not appear
          in its attribute list. [attribute_name] is the offending name. One
          error per unknown attribute, in key order. Renders as
          [create: "<table_name>": unknown key attribute "<attribute_name>"]. *)
  | Create_table_repeated_key_attribute of {
      table_name : string;
      attribute_name : string;
    }
      (** The new table's key refinement names the same attribute twice.
          [attribute_name] is the duplicated name. One error per duplicate
          occurrence beyond the first. Renders as
          [create: "<table_name>": key attribute "<attribute_name>" appears
           twice]. *)
  | Create_table_unknown_generated_attribute of {
      table_name : string;
      attribute_name : string;
    }
      (** The new table is to generate [attribute_name], which isn't one of its
          attributes. Renders as
          [create: "<table_name>": unknown attribute "<attribute_name>" to
           generate]. *)
  | Create_table_unsupported_generated_kind of {
      table_name : string;
      attribute_name : string;
      kind : Scalar.kind;
    }
      (** The new table is to generate [attribute_name], of kind [kind], but a
          table only knows how to generate a [Uuid]. An optional [Uuid] doesn't
          count, so that leaving the attribute out only ever means one thing.
          Renders as
          [create: "<table_name>": can't generate "<attribute_name>": it's
           <kind>, and only a uuid can be generated]. *)
  | Requalify_input_wrong_rung of {
      qualifier : string;
      actual : Plan_kind.rung;
    }
      (** A [Requalify] operator's input is neither a relation nor a row.
          [qualifier] is the operator's new qualifier, and [actual] is the
          best-effort rung classification of the input subtree. The renderer
          turns it into [as: "q": expected a relation or row, got <actual>],
          naming the [as q] the user wrote. *)
  | Requalify_repeated_attribute of {
      qualifier : string;
      attribute_name : string;
    }
      (** A [Requalify] operator's input has two attributes with the bare name
          [attribute_name], which would collide once both take [qualifier].
          Emitted once per repeated name, and rendered with the same prefix as
          [Requalify_input_wrong_rung], as in
          [as: "q": two attributes named "id"; project or rename one]. *)
  | Insert_source_wrong_rung of { table_name : string; actual : Plan_kind.rung }
      (** An [Insert]'s source is neither a relation nor a row: for example a
          type piped into [insert into]. [actual] is the best-effort rung
          classification of the source subtree. The renderer turns it into
          [insert: into "<table_name>": expected a relation or row, got
           <actual>]. *)
  | Operator_input_wrong_rung of {
      written_as : string;
      actual : Plan_kind.rung;
    }
      (** A relational operator's input is not a relation: a [Restrict]'s or a
          [Project]'s input, or either side of a [Cross_product]. [written_as]
          comes from the operator. A restrict's or project's own checks are
          skipped then, since a non-relation input has no attributes to check
          them against. A cross product reports each such side, left first; a
          [join] lowers to a [Restrict] over a [Cross_product], so a
          non-relation piped into [join] reports this too. The renderer turns it
          into [<written_as>: expected a relation, got <actual>]. For a row, it
          adds a hint to wrap it in [[ ]], as it does for every error below that
          expects a relation. *)
  | Subquery_wrong_rung of { written_as : string; actual : Plan_kind.rung }
      (** A subquery is not a relation. [written_as] is the function that holds
          it, such as [exists]. The renderer turns it into
          [<written_as>: expected a relation, got <actual>]. *)
  | Subquery_writes of { written_as : string }
      (** A subquery inserts, creates or drops a table. Subqueries are
          read-only, since one may run once per row of its operator's input, and
          how often it runs mustn't change the result. [written_as] is the
          function that holds it, such as [exists]. The renderer turns it into
          [<written_as>: a subquery can't insert, create or drop]. *)
  | Subquery_attribute_count of { written_as : string; count : int }
      (** A subquery that must give one value per row, such as an [in]'s, has
          [count] attributes rather than one. [written_as] is the function that
          holds it. Checked only when the subquery has no errors of its own. The
          renderer turns it into
          [<written_as>: expected a subquery with one attribute, got <count>].
      *)
  | In_kind_mismatch of {
      value : Logical.t Expression.t;
      value_kind : Scalar.kind;
      attribute_name : string;
      attribute_kind : Scalar.kind;
    }
      (** An [in]'s [value] has a different kind from the subquery's single
          attribute, named [attribute_name]. The renderer turns it into
          [in: can't look for `<value>` (<value_kind>) among "<attribute_name>"
           (<attribute_kind>)]. *)
  | Cross_product_shared_attributes of {
      written_as : string;
      attribute_names : string list;
    }
      (** A [Cross_product]'s two inputs share attributes: the same qualifier
          and name on both sides, as in a table crossed with itself. The result
          would have attributes no reference could tell apart. [written_as] is
          the cross product's [written_as]. [attribute_names] holds each shared
          attribute formatted as [qualifier.name], in the right input's order.
          The renderer turns it into
          [<written_as>: both sides have "users.id", ...; use `as` to give one
           side another qualifier]. Because a [join] lowers to a
          [Cross_product], a self-join reports this too. *)
  | Create_table_source_wrong_rung of {
      table_name : string;
      actual : Plan_kind.rung;
    }
      (** A [Create_table]'s source is neither a relation nor a relation type,
          so it gives no type for the new table. The renderer turns it into
          [create: "<table_name>": expected a relation, got <actual>]. *)
  | Ordering_operator_on_unordered_kind of {
      written_as : string;
      comparison_operator : Expression.comparison_operator;
      kind : Scalar.kind;
    }
      (** A comparison expression uses an ordering operator ([<], [<=], [>],
          [>=]) on a kind without a meaningful order: [Bool] or any optional
          kind. [kind] carries the first such operand's kind so the renderer can
          name it, and for an optional kind suggest a default with [??]. Emitted
          only when the operands' kinds already agree, so
          [Compare_kind_mismatch] never overlaps with this error on the same
          node. Renders as
          [<written_as>: ordering operator `<operator>` is not defined for
           <kind>], followed by [; give a default with `??` first] for an
          optional kind. *)

val render : t -> string
(** [render error] formats [error] for a human reader, with a lowercase prefix
    naming what the user wrote: the operator, spelled as the user types it (for
    example [insert: ...], [restrict: ...], [cross: ...]), or the kind of
    literal (for example [relation literal: ...]). *)
