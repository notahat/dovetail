(** Logical relational-algebra plans.

    A logical plan is the layer between the surface AST and the physical
    operators that {!Eval} executes. Logical operators describe *what* a query
    computes — read these rows, keep these attributes, join on this predicate —
    without committing to *how*. {!Translate} turns logical operators into a
    physical plan that picks an execution strategy.

    Constructor names follow relational-algebra terms (σ → [Restrict], π →
    [Project], × → [Cross_product]) rather than SQL keywords. Both the RA and
    SQL surfaces lower their own vocabulary onto these constructors.

    Those three operators and [Scan] carry [written_as], the name of what the
    user wrote that lowered to the operator, such as [restrict] or [where]. A
    bare table name in RA has no operator to name, so its scan is [scan].
    {!Typecheck} uses it as the prefix of the operator's errors, so an error
    names something the user typed rather than the operator behind it. Only the
    plan as lowered needs it right: {!Simplify} keeps one of the names when it
    merges operators, and {!Translate} drops it. *)

open Dovetail_core

type t =
  | Scan of { table_name : string; written_as : string }
      (** [Scan { table_name; _ }] reads every row of [table_name]. The logical
          operator carries no execution detail; it's the [Translate] layer's job
          to pick a [Full_scan], a [Key_range_scan] or a [Key_lookup]. *)
  | Restrict of { input : t; predicate : t Expression.t; written_as : string }
      (** [Restrict { input; predicate; _ }] keeps the rows of [input] for which
          [predicate] holds. The constructor name follows the relational-algebra
          term for σ; the executor convention (Filter) takes over once
          {!Translate} has run. *)
  | Project of {
      input : t;
      entries : Projection.entry list;
      written_as : string;
    }
      (** [Project { input; entries; _ }] narrows [input] to the attributes
          [entries] name, in the order given. Mirrors π in the relational
          algebra. An entry can stand for every attribute with a qualifier,
          which {!Projection.expand} turns into single attributes given
          [input]'s kind. The output keeps the input's key when every key
          attribute is among the expanded attributes, and has none otherwise;
          see {!Projection.result_kind}. *)
  | Cross_product of { left : t; right : t; written_as : string }
      (** [Cross_product { left; right; _ }] is the cartesian product (×) of the
          two inputs: every (left, right) row pair. The result row kind is
          [left]'s attributes followed by [right]'s, with qualifiers preserved.
          The output has no key. *)
  | Relation_literal of { kind : Relation.kind; rows : Scalar.value list list }
      (** [Relation_literal { kind; rows }] is a relation given directly by its
          contents, with the row kind declared up front. Each row in [rows] is a
          list of values in the order of [kind.row_kind]'s attributes. The empty
          form ([rows = []]) is valid because the kind is declared directly, not
          inferred from a first row. *)
  | Insert of { table_name : string; source : t }
      (** [Insert { table_name; source }] writes [source] to [table_name], every
          row of a relation or a single row, and yields the rows it wrote, as a
          relation of the table's kind. Those rows are some of the table's, so
          its key holds for them too. Insert declares [`Write] in
          {!required_access}, which is how the REPL knows to open a write
          transaction for any plan that contains it.

          The result is a relation even when [source] is a row, so that an
          insert always yields the same kind for the same table. A relation also
          prints with a heading, which a row doesn't, so a [none] in it can be
          pasted back.

          The result doesn't say how many rows were written. A plan yields one
          term, and a count beside it would be something no later operator could
          use. *)
  | Requalify of { input : t; qualifier : string }
      (** [Requalify { input; qualifier }] replaces the qualifier of every
          attribute of [input]'s row kind with [qualifier]. [input] is either a
          relation (yields a relation with the same rows under the new kind) or
          a row (yields a row under the new kind). Two attributes that share a
          bare name would collide, which {!Typecheck} reports before the plan
          runs. *)
  | Type_of of { input : t }
      (** [Type_of { input }] yields [input]'s type rather than its value: a
          scalar kind for an [Expression], a row kind for a row literal
          (possibly requalified), and a relation kind for anything else. {!Eval}
          works the kind out statically, without opening any cursors. The node
          sits at a plan's root only. [Lower] rejects a [type] whose input is
          already a type: another [type], a row type literal or a relation type
          literal. {!required_access} recurses into [input], so a [Type_of] over
          a read-only sub-plan stays read-only. *)
  | Expression of t Expression.t
      (** [Expression expression] is a whole query that is an expression, such
          as [1], [1 = 1] or [only(r)], yielding the expression's value.
          {!Typecheck} checks it with no rows in scope, so a name in it is an
          unknown attribute. Sits at a plan's root only; the relational
          operators (Restrict, Project, …) expect relation-typed inputs, so a
          scalar source flows through rungs that match it (currently only
          [Type_of]). Reports [`Read] from {!required_access}, as [Restrict]
          does whatever its predicate's subqueries need: {!Typecheck} rejects a
          subquery that writes. *)
  | Drop_table of { table_name : string }
      (** [Drop_table { table_name }] removes [table_name] from the catalog and
          its storage. A leaf operator with no input. Reports [`Write] from
          {!required_access}. Yields a one-row relation whose one attribute,
          [dropped], holds [table_name]. *)
  | Create_index of { table_name : string; attribute_name : string }
      (** [Create_index { table_name; attribute_name }] makes an index on one
          attribute of a table, with an entry for every row it has. A leaf
          operator with no input. Reports [`Write] from {!required_access}.
          Yields a one-row relation whose attributes, [table] and [attribute],
          hold the two names. *)
  | Create_table of {
      table_name : string;
      source : t;
      generated_attribute : string option;
    }
      (** [Create_table { table_name; source; generated_attribute }] creates a
          table named [table_name]. [source] yields either a relation type,
          which creates an empty table of that type, or a relation, which
          creates a table of its type seeded with its rows in the same write
          transaction. Either way typecheck works out and checks the new table's
          type before anything runs. [generated_attribute] is the bare name of
          the attribute the table will generate values for, if any, as
          {!Table_declaration} describes. Reports [`Write] from
          {!required_access} (and recurses into [source]'s access). Yields a
          one-row relation whose one attribute, [created], holds [table_name].
      *)
  | Row_literal of {
      attribute_values : (Row.attribute_reference * Scalar.value) list;
    }
      (** [Row_literal { attribute_values }] is a plan whose source is a literal
          row, with no scan or storage involved. [attribute_values] carries the
          row's bindings in source order; each entry pairs an attribute
          reference (qualified [qualifier.name] or bare [name]) with its value.
          Lowering rejects a reference written twice, so the list has no
          repeats. Sits at a plan's root only; the row's kind is derived eagerly
          from the values' scalar kinds and the references' qualifiers. Reports
          [`Read] from {!required_access}. *)
  | Relation_type_literal of Relation.kind
      (** [Relation_type_literal kind] is a plan whose source is the relation
          type [kind] itself, written as a literal, so it yields a type rather
          than rows. A leaf with no storage involved. Reports [`Read] from
          {!required_access}. *)
  | Row_type_literal of Row.kind
      (** [Row_type_literal row_kind] is a plan whose source is the row type
          [row_kind] itself, written as a literal. Like [Relation_type_literal],
          a leaf that yields a type. *)
  | Tables
      (** [Tables] yields a one-attribute [(name: string)] relation with one row
          per table in the database, in byte order of their names. A leaf.
          Reports [`Read] from {!required_access}. *)

val required_access : t -> [ `Read | `Write ]
(** [required_access plan] walks [plan] and returns the strongest transaction
    permission any operator in the tree needs: [`Write] if it has an [Insert],
    [Create_table], [Create_index] or [Drop_table] anywhere, and [`Read]
    otherwise. The REPL uses the result to choose between
    {!Dovetail_storage.Engine.with_read_transaction} and
    {!Dovetail_storage.Engine.with_write_transaction} before translation, so a
    read-only query isn't unnecessarily serialised against LMDB's writer lock.
*)

val format : Format.formatter -> t -> unit
(** [format formatter plan] writes [plan] to [formatter] as an indented tree,
    one operator per line, with each operator's inputs indented two spaces
    further than the operator itself. Operators render their constructor name
    followed by their distinguishing parameters in parentheses
    ([Scan(table_name)], [Restrict(predicate)], [Project(entries)],
    [Relation_literal(attributes=..., rows=N)], [Insert(table_name)]). Operators
    with no parameters, such as [Cross_product], render bare. Each subquery in
    an operator's expressions follows the operator's inputs, as a [subquery:]
    line at the inputs' indent with its plan one level deeper. The output is for
    EXPLAIN-style debug printing -- the [--show-logical] flag on the binary is
    the primary consumer. *)
