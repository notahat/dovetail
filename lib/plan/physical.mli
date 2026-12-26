(** Physical relational-algebra plans.

    A physical plan is what {!Eval} executes. Each constructor maps to a
    concrete execution strategy: storage cursors, nested-loop joins, key
    lookups, and so on. The earlier representations ({!Logical}, {!Ast}) are
    progressively translated down into this one. *)

open Dovetail_core

type t =
  | Create_table of {
      table_name : string;
      source : t;
      generated_attribute : string option;
    }
      (** [Create_table { table_name; source; generated_attribute }] creates a
          table named [table_name], in the active write transaction: registers
          its declaration, which is its kind and [generated_attribute], in the
          catalog and provisions its storage subDB. [source] yields a relation
          type, giving an empty table of that type, or a relation, giving a
          table of its type seeded with its rows. Typecheck has already checked
          the type's shape, key included, and the generated attribute.
          {!relation_kind_of} on the node reports a one-row [(created : string)]
          result -- the source's kind is not the node's result kind. *)
  | Cross_product of { left : t; right : t }
      (** [Cross_product { left; right }] yields every (left, right) row pair,
          executed as a nested loop with the right side materialised once. The
          result row kind is [left]'s attributes followed by [right]'s, with
          qualifiers preserved, and no declared key. Cross product preserves the
          multiplicity tag, since pairing two rows can only duplicate values
          that the inputs already had. A cross product with a condition becomes
          one of the join operators instead. *)
  | Drop_table of { table_name : string }
      (** [Drop_table { table_name }] removes [table_name] from the catalog and
          deletes the subDBs of its rows and indexes, all in the active write
          transaction. {!relation_kind_of} reports a one-row
          [(dropped : string)] result. *)
  | Create_index of { table_name : string; attribute_name : string }
      (** [Create_index { table_name; attribute_name }] makes an index on one
          attribute of a table, with an entry for every row it has, all in the
          active write transaction. {!relation_kind_of} reports a one-row
          [(table : string, attribute : string)] result. *)
  | Expression of expression
      (** [Expression expression] is a whole query that is an expression, such
          as [1], [1 = 1] or [only(r)]. {!Eval} reads it once, outside any row,
          and hands its value down the pipe as a {!Term.Scalar_value}. Typecheck
          has checked it with no rows in scope, so it holds no attribute. Sits
          at a plan's root only; {!relation_kind_of} must not be called on it,
          since the operator's result is a scalar value, not a relation. The
          [Type_of] evaluator handles an [Expression] input specially, working
          out its {!Scalar.kind} without reading it. *)
  | Filter of { input : t; predicate : expression }
      (** [Filter { input; predicate }] yields the rows from [input] for which
          [predicate] holds. Kind and multiplicity tag are passed through from
          [input] -- filtering preserves whether the input is a set or a bag. *)
  | Full_scan of { table_name : string }
      (** [Full_scan { table_name }] reads every row of [table_name] in key
          order via a cursor over the table's storage subDB. *)
  | Hash_join of {
      left : t;
      right : t;
      left_join_reference : Row.attribute_reference;
      right_join_reference : Row.attribute_reference;
      build_side : [ `Left | `Right ];
    }
      (** [Hash_join { left; right; left_join_reference; right_join_reference;
           build_side }] yields every (left, right) row pair whose values at the
          two join attributes are equal. [left_join_reference] names an
          attribute of [left]'s own attributes, and [right_join_reference] one
          of [right]'s, never an attribute of an enclosing row. {!Typecheck} has
          made the two attributes the same kind. Kind construction matches
          [Nested_loop_join]: [left]'s attributes followed by [right]'s,
          qualifiers preserved, and no declared key.

          {!Eval} reads the [build_side] into a hash table keyed on its join
          attribute, then streams the other side and looks up each row's join
          value, so it considers only the pairs whose join values are equal.
          Holding a row in memory costs more than streaming one, so the
          [build_side] should be the side with fewer rows. The choice changes
          the order of the rows, but nothing else about the result: they come
          out in the streamed side's order, with each one's matches in the build
          side's order. *)
  | Lookup_join of {
      outer : t;
      inner_table_name : string;
      inner_qualifier : string option;
      inner_predicate : expression option;
      lookup : lookup;
      inner_position : [ `Left | `Right ];
    }
      (** [Lookup_join { outer; inner_table_name; inner_qualifier;
           inner_predicate; lookup; inner_position }] streams [outer], and for
          each of its rows finds the rows of the table [inner_table_name] that
          [lookup] asks for, without reading the others. An outer row is joined
          with each row found, and dropped if there are none.

          [inner_qualifier], when there is one, replaces the qualifier of the
          inner's attributes, as [Requalify] does, both in the join's result and
          in the names [inner_predicate] uses. {!Typecheck} rejects a rename
          that would give two attributes the same name.

          [inner_predicate], when there is one, filters the inner: a row that's
          found joins only if the predicate holds for it. The predicate's names
          resolve in the inner row alone, then in any enclosing rows, never in
          the outer row. That's why it can't be a [Filter] above the join:
          there, a bare name could be ambiguous, and a name meant for an
          enclosing row could match an attribute of [outer].

          [inner_position] records where the inner sat in the original logical
          [Cross_product]: [`Left] produces
          [inner.attributes @ outer.attributes], [`Right] produces
          [outer.attributes @ inner.attributes]. The tag exists so the
          lookup-join rewrite doesn't silently reorder a query's output
          attributes when the optimisation flips outer and inner --
          optimisations are observable in the plan and in performance, not in
          the result shape.

          The output has no declared key, matching [Nested_loop_join] and
          [Cross_product]. *)
  | Key_range_scan of { table_name : string; range : Attribute_range.t }
      (** [Key_range_scan { table_name; range }] reads only the rows of
          [table_name] that are in [range], in key order, via
          [Storage.Table.with_rows_in_range]. The result has the table's kind.

          [range]'s attributes are the first of the table's key, in declared
          order, and it has at least one. Each value is of its attribute's kind,
          because {!Typecheck} makes the two sides of a comparison agree. *)
  | Key_lookup of { table_name : string; key : (string * Scalar.value) list }
      (** [Key_lookup { table_name; key }] fetches the single row in
          [table_name] whose key equals [key], via [Storage.Table.lookup]. The
          result is a relation with the table's full kind and either zero or one
          rows. Always cheaper than a [Full_scan] when the predicate fixes the
          key.

          [key] pairs the name of each of the key's attributes with its value,
          in declared order. Each value is of its attribute's kind, because
          {!Typecheck} makes the two sides of the predicate's equality agree. *)
  | Index_scan of {
      table_name : string;
      attribute_name : string;
      value : Scalar.value;
    }
      (** [Index_scan { table_name; attribute_name; value }] reads only the rows
          of [table_name] whose [attribute_name] is [value], through the index
          on that attribute, via [Storage.Table.with_rows_in_range]. A [value]
          of [None] asks for the rows where it's missing. The result has the
          table's kind. Its rows come in key order, unless their keys are too
          long to fit in an index entry whole.

          The attribute has an index. [value] is of the attribute's kind, or is
          [None] if the attribute is optional, because {!Typecheck} makes the
          two sides of the predicate's equality agree. *)
  | Insert of { table_name : string; source : t }
      (** [Insert { table_name; source }] writes [source] to [table_name], every
          row of a relation or a single row, and yields the rows it wrote, as a
          relation of the table's kind. {!Eval} handles it as a regular case,
          writing rows inside the active write transaction. *)
  | Nested_loop_join of { left : t; right : t; predicate : expression }
      (** [Nested_loop_join { left; right; predicate }] yields every (left,
          right) row pair for which [predicate] holds, executed as a nested loop
          with the right side materialised once and the predicate fused into the
          inner loop. Kind construction matches [Cross_product]: [left]'s
          attributes followed by [right]'s, qualifiers preserved, and no
          declared key.

          Per-pair work is the same as [Filter (Cross_product ...)].
          {!Translate} emits it for a join that can be neither a [Lookup_join]
          nor a [Hash_join]. *)
  | Project of { input : t; items : Projection.t }
      (** [Project { input; items }] yields the rows from [input] narrowed to
          the attributes [items] name, in the order given. The output keeps the
          input's key when every key attribute is among them, and has none
          otherwise; see {!Projection.result_kind}. *)
  | Relation_literal of { kind : Relation.kind; rows : Scalar.value list list }
      (** [Relation_literal { kind; rows }] yields a relation whose row kind is
          declared up front. Each row in [rows] is a list of values in the order
          of [kind.row_kind]'s attributes. The empty form ([rows = []]) is valid
          because the kind is declared directly, not inferred from a first row.
          {!Eval} uses [kind] directly. *)
  | Relation_type_literal of Relation.kind
      (** [Relation_type_literal kind] yields [kind] itself, as a
          {!Term.Relation_kind}, with no storage or cursors. Sits at a plan's
          root only; {!relation_kind_of} has no relation kind to give for it,
          since its result is a type. *)
  | Row_literal of {
      attribute_values : (Row.attribute_reference * Scalar.value) list;
    }
      (** [Row_literal { attribute_values }] yields the literal row directly —
          no storage, no cursors. Each entry pairs an attribute reference
          (qualified [qualifier.name] or bare [name]) with its value. {!Eval}
          assembles a {!Row.t} from [attribute_values] and hands it down the
          pipe as a {!Term.Row_value}; the row's attribute kinds come from the
          values' scalar kinds, and the qualifiers come from the references.
          Sits at a plan's root only; {!relation_kind_of} must not be called on
          it, since the operator's result is a row value, not a relation. The
          [Type_of] evaluator handles a [Row_literal] input specially, computing
          the corresponding {!Row.kind} directly. *)
  | Row_type_literal of Row.kind
      (** [Row_type_literal row_kind] yields [row_kind] itself, as a
          {!Term.Row_kind}. Like [Relation_type_literal], it sits at a plan's
          root only. *)
  | Tables
      (** [Tables] yields a one-attribute [(name: string)] relation listing
          every table in the database, in byte order of their names.
          {!relation_kind_of} reports the static result kind, so [tables | type]
          falls out of the default dispatch in [Eval_type_of.evaluate]. *)
  | Type_of of { input : t }
      (** [Type_of { input }] yields [input]'s kind rather than its value: a
          scalar kind for an [Expression], a row kind for a row literal
          (possibly requalified), and otherwise the relation kind
          {!relation_kind_of} gives. {!Eval} works the kind out without opening
          any cursors. The node sits at the root of a plan only;
          {!relation_kind_of} must not be called on a [Type_of] directly, since
          the operator's evaluation result is a kind, not a relation. *)
  | Requalify of { input : t; qualifier : string }
      (** [Requalify { input; qualifier }] replaces the qualifier of every
          attribute of [input]'s row kind with [qualifier]. {!Eval} runs the
          input, builds the new kind, and emits the input's rows unchanged under
          it. Accepts either a relation ({!Term.Relation_value}) or a row
          ({!Term.Row_value}) on the input. Two attributes that share a bare
          name would collide; {!Typecheck} rejects that, {!relation_kind_of}
          raises [Invalid_argument] on it, and evaluation assumes it never
          happens. *)

(** How a [Lookup_join] finds the rows of its inner table that match a row of
    its outer. *)
and lookup =
  | By_key of (string * Row.attribute_reference) list
      (** Each pair is an attribute of the inner's key, by its bare name, and
          the attribute of the outer that gives its value. The key attributes
          are the first of the inner's key, in declared order, and there's at
          least one. If they're the whole key, each lookup finds at most one
          row. Otherwise it finds the rows whose key starts with those values,
          which are next to each other in the table. An outer attribute has the
          kind of its key attribute, or that made optional, because {!Typecheck}
          makes the two sides of the join's equality agree. *)
  | By_index of {
      attribute_name : string;
      outer_reference : Row.attribute_reference;
    }
      (** Finds the rows whose [attribute_name], one of the inner's attributes
          that has an index, equals the outer attribute [outer_reference]. The
          outer attribute is a table's whole key, so its value is never missing.
      *)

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

val relation_kind_of :
  find_table:(string -> Table_summary.t option) -> t -> Relation.kind
(** [relation_kind_of ~find_table plan] returns [plan]'s result kind — the
    {!Relation.kind} {!Eval} would hand its continuation, without opening any
    cursors or pulling any rows.

    [find_table] supplies the kind for the [Full_scan] / [Key_range_scan] /
    [Key_lookup] / [Index_scan] / [Lookup_join] / [Insert] cases that reference
    a stored table; the other operators compute their kind from their inputs
    alone. It's a function rather than a {!Schema.t} because execution calls
    [relation_kind_of] inside a transaction, where it looks each table up in
    storage as needed. Raises [Invalid_argument] when [find_table] doesn't know
    a referenced table, or when a [Requalify] or an [inner_qualifier] would give
    two attributes the same name.

    [plan] must yield a relation: a [Type_of], a type literal, a row literal, or
    an [Expression] has no relation kind, and asking for one is a broken
    invariant ([assert false]), not a recoverable error. {!term_kind_of} gives a
    kind for those too. *)

val term_kind_of :
  find_table:(string -> Table_summary.t option) -> t -> Term.kind
(** [term_kind_of ~find_table plan] is the kind of the term [plan] hands its
    continuation, worked out without opening any cursors: a scalar kind for an
    [Expression], a row kind for a row literal, possibly wrapped in
    [Requalify]s, [Kind] for a [Type_of] or a type literal, and
    {!relation_kind_of}'s relation kind for anything else. This is what the
    [type] operator reports.

    Raises [Invalid_argument] as {!relation_kind_of} does, and also when a
    [Requalify] would give two of a row's attributes the same name.

    Pre: [plan] has passed {!Typecheck}. An [Only] whose subquery doesn't have
    exactly one attribute, or an expression that refers to an attribute, fails
    with [assert false]. *)

val inner_row_kind :
  find_table:(string -> Table_summary.t option) ->
  inner_table_name:string ->
  inner_qualifier:string option ->
  Row.kind
(** [inner_row_kind ~find_table ~inner_table_name ~inner_qualifier] is the row
    kind of a [Lookup_join]'s inner rows: [inner_table_name]'s, with its
    qualifier replaced by [inner_qualifier] if there is one. It's the row an
    [inner_predicate] is evaluated against. Raises [Invalid_argument] as
    {!relation_kind_of} does. *)

val format : Format.formatter -> t -> unit
(** [format formatter plan] writes [plan] to [formatter] as an indented tree,
    one operator per line, with each operator's inputs indented two spaces
    further than the operator itself. Every operator renders its name followed
    by its distinguishing parameters inside parentheses
    ([Full_scan(table_name)], [Filter(predicate)], [Project(items)],
    [Key_range_scan(table_name, name>=VALUE)],
    [Key_lookup(table_name, name=VALUE)], [Index_scan(table_name, name=VALUE)],
    [Nested_loop_join(predicate)],
    [Hash_join(left_join=..., right_join=..., build_side=...)],
    [Lookup_join(inner=..., key name=ATTRIBUTE, inner_position=...)], or with
    [index] in place of [key], and with [inner_qualifier=...] and
    [inner_predicate=...] added when they're set,
    [Relation_literal(attributes=..., rows=N)], [Insert(table_name)]). Operators
    with no parameters, such as [Cross_product], [Tables] and [Type_of], render
    bare. Each subquery in an operator's expressions follows the operator's
    inputs, as a [subquery:] line at the inputs' indent with its plan one level
    deeper. A subquery marked [Once] is labelled
    [subquery (same for every row):] instead. The output is for EXPLAIN-style
    debug printing -- the [--show-physical] flag on the binary is the primary
    consumer. *)
