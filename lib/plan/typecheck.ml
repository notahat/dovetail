module Catalog = Dovetail_core.Catalog
module Expression = Dovetail_core.Expression
module Relation = Dovetail_core.Relation
module Row = Dovetail_core.Row
module Scalar = Dovetail_core.Scalar
module Term = Dovetail_core.Term

type rung = Scalar | Row | Relation | Catalog | Kind

type error =
  | Insert_column_mismatch of {
      table_name : string;
      missing : string list;
      extra : string list;
    }
  | Insert_kind_mismatch of {
      table_name : string;
      column : string;
      expected : Scalar.kind;
      actual : Scalar.kind;
    }
  | Insert_repeated_column of { table_name : string; column : string }
  | Unresolved_column of {
      column_reference : Row.column_reference;
      scope : Row.kind list;
      operator : string;
    }
  | Compare_kind_mismatch of {
      operator : string;
      left : Logical.t Expression.t;
      left_kind : Scalar.kind;
      right : Logical.t Expression.t;
      right_kind : Scalar.kind;
    }
  | Boolean_operand_required of {
      operator : string;
      logical_op : string;
      operand : Logical.t Expression.t;
      operand_kind : Scalar.kind;
    }
  | Predicate_not_boolean of {
      operator : string;
      expression : Logical.t Expression.t;
      actual_kind : Scalar.kind;
    }
  | Unknown_table of { operator : string; table_name : string }
  | Projection_duplicate_column of {
      operator : string;
      column_reference : Row.column_reference;
    }
  | Relation_literal_kind_mismatch of {
      row_index : int;
      column : string;
      expected : Scalar.kind;
      actual : Scalar.kind;
    }
  | Relation_literal_unknown_key_column of { column : string }
  | Relation_literal_repeated_key of { key : (string * Scalar.value) list }
  | Create_table_no_fields of { table_name : string }
  | Create_table_repeated_column of { table_name : string; column : string }
  | Create_table_no_key of { table_name : string }
  | Create_table_row_type_source of { table_name : string }
  | Create_table_composite_key of { table_name : string; columns : string list }
  | Create_table_unsupported_key_kind of {
      table_name : string;
      column : string;
      kind : Scalar.kind;
    }
  | Create_table_primary_key_unknown_column of {
      table_name : string;
      column : string;
    }
  | Create_table_primary_key_duplicate_column of {
      table_name : string;
      column : string;
    }
  | Tables_input_wrong_rung of { actual : rung }
  | Requalify_input_wrong_rung of { qualifier : string option; actual : rung }
  | Requalify_repeated_column of { qualifier : string option; column : string }
  | Insert_source_wrong_rung of { table_name : string; actual : rung }
  | Restrict_input_wrong_rung of { actual : rung }
  | Project_input_wrong_rung of { actual : rung }
  | Exists_input_wrong_rung of { actual : rung }
  | Exists_subquery_writes
  | Cross_product_input_wrong_rung of { actual : rung }
  | Cross_product_shared_columns of { columns : string list }
  | Create_table_source_wrong_rung of { table_name : string; actual : rung }
  | Ordering_operator_on_unordered_kind of {
      operator : string;
      comparison_op : Expression.comparison_op;
      kind : Scalar.kind;
    }

(* Source-flavoured description of an expression node, used inside the
   renderer for [Boolean_operand_required]: "column %S" or "literal %s",
   naming a literal by its kind. Compound arms fall back to a generic
   label. *)
let describe_expression : Logical.t Expression.t -> string = function
  | Column reference ->
      Printf.sprintf "column %S" (Row.format_column_reference reference)
  | Literal value ->
      Printf.sprintf "literal %s" (Scalar.kind_to_string (Scalar.kind_of value))
  | Compare _ -> "comparison expression"
  | And _ -> "and expression"
  | Or _ -> "or expression"
  | Not _ -> "not expression"
  | Exists _ -> "exists expression"

(* Render a comparison operator the way it appears in source. *)
let render_comparison_op : Expression.comparison_op -> string = function
  | Equal -> "="
  | NotEqual -> "<>"
  | Less -> "<"
  | LessEqual -> "<="
  | Greater -> ">"
  | GreaterEqual -> ">="

(* Ordering operators have a meaningful comparison only on kinds with a
   natural order. Mirrors [Expression]'s internal definition; duplicated
   here so [Typecheck] does not depend on private [Expression] helpers. *)
let is_ordering_op : Expression.comparison_op -> bool = function
  | Less | LessEqual | Greater | GreaterEqual -> true
  | Equal | NotEqual -> false

let is_ordered_kind : Scalar.kind -> bool = function
  | Int64 | String -> true
  | Bool -> false

(* Symmetric difference of [expected] and [actual] as two lists: the names
   in [expected] but not in [actual] and the names in [actual] but not in
   [expected]. Each result preserves the order of its source list. *)
let multiset_difference ~expected ~actual =
  let missing = List.filter (fun name -> not (List.mem name actual)) expected in
  let extra = List.filter (fun name -> not (List.mem name expected)) actual in
  (missing, extra)

(* [rung] with its article, as in "got a row". *)
let render_rung : rung -> string = function
  | Scalar -> "a scalar"
  | Row -> "a row"
  | Relation -> "a relation"
  | Catalog -> "a catalog"
  | Kind -> "a type"

(* The prefix for a [Requalify] error, naming what the user wrote: the old
   syntax's [unqualify] for no qualifier, or [as] and the new qualifier. *)
let requalify_prefix = function
  | None -> "unqualify"
  | Some qualifier -> Printf.sprintf "as: %S" qualifier

let render = function
  | Insert_column_mismatch { table_name; missing; extra } ->
      let halves =
        (if missing = [] then []
         else
           [
             Printf.sprintf "missing column(s): %s" (String.concat ", " missing);
           ])
        @
        if extra = [] then []
        else
          [ Printf.sprintf "unknown column(s): %s" (String.concat ", " extra) ]
      in
      Printf.sprintf "insert: into %S: %s" table_name
        (String.concat "; " halves)
  | Insert_kind_mismatch { table_name; column; expected; actual } ->
      Printf.sprintf "insert: into %S: column %S expects %s, got %s" table_name
        column
        (Scalar.kind_to_string expected)
        (Scalar.kind_to_string actual)
  | Insert_repeated_column { table_name; column } ->
      Printf.sprintf
        "insert: into %S: two attributes named %S; project or rename one"
        table_name column
  | Unresolved_column { column_reference; scope; operator } ->
      let detail =
        match Row.find_in_scope scope column_reference with
        | Error message -> message
        (* Constructed only when resolution failed, so the lookup must
           fail the same way at render time. *)
        | Ok _ -> assert false
      in
      Printf.sprintf "%s: %s" operator detail
  | Compare_kind_mismatch { operator; left; left_kind; right; right_kind } ->
      Format.asprintf "%s: can't compare %a (%s) with %a (%s)" operator
        Expression.format left
        (Scalar.kind_to_string left_kind)
        Expression.format right
        (Scalar.kind_to_string right_kind)
  | Boolean_operand_required { operator; logical_op; operand; operand_kind } ->
      let operand_description = describe_expression operand in
      let operand_kind_name = Scalar.kind_to_string operand_kind in
      if logical_op = "not" then
        Printf.sprintf "%s: %s requires a bool operand: %s is %s" operator
          logical_op operand_description operand_kind_name
      else
        Printf.sprintf "%s: %s requires bool operands: %s is %s" operator
          logical_op operand_description operand_kind_name
  | Predicate_not_boolean { operator; expression = _; actual_kind } ->
      Printf.sprintf "%s: predicate position requires bool, got %s" operator
        (Scalar.kind_to_string actual_kind)
  | Unknown_table { operator = "insert"; table_name } ->
      Printf.sprintf "insert: into %S: unknown table" table_name
  | Unknown_table { operator; table_name } ->
      Printf.sprintf "%s: unknown table %S" operator table_name
  | Projection_duplicate_column { operator; column_reference } ->
      Printf.sprintf "%s: duplicate column %S" operator
        (Row.format_column_reference column_reference)
  | Relation_literal_kind_mismatch { row_index; column; expected; actual } ->
      Printf.sprintf "relation literal: row %d: column %S expects %s, got %s"
        row_index column
        (Scalar.kind_to_string expected)
        (Scalar.kind_to_string actual)
  | Relation_literal_unknown_key_column { column } ->
      Printf.sprintf "relation literal: key column %S is not in the type" column
  | Relation_literal_repeated_key { key } ->
      let describe_key_column (column, value) =
        column ^ " = " ^ Scalar.to_string value
      in
      Printf.sprintf "relation literal: more than one row has %s"
        (String.concat ", " (List.map describe_key_column key))
  | Create_table_no_fields { table_name } ->
      Printf.sprintf "create: %S: column list is empty" table_name
  | Create_table_repeated_column { table_name; column } ->
      Printf.sprintf
        "create: %S: two attributes named %S; project or rename one" table_name
        column
  | Create_table_no_key { table_name } ->
      Printf.sprintf "create: %S: the type has no key; mark one attribute `key`"
        table_name
  | Create_table_row_type_source { table_name } ->
      Printf.sprintf
        "create: %S: expected a relation type, got a row type; wrap it in `[ ]`"
        table_name
  | Create_table_composite_key { table_name; columns } ->
      Printf.sprintf
        "create: %S: the key is %s; only a key of one attribute is supported"
        table_name
        (String.concat ", " columns)
  | Create_table_unsupported_key_kind { table_name; column; kind } ->
      Printf.sprintf "create: %S: key %s is %s; only an int64 key is supported"
        table_name column
        (Scalar.kind_to_string kind)
  | Create_table_primary_key_unknown_column { table_name; column } ->
      Printf.sprintf "create: %S: primary key column %S not in column list"
        table_name column
  | Create_table_primary_key_duplicate_column { table_name; column } ->
      Printf.sprintf "create: %S: primary key column %S appears twice"
        table_name column
  | Tables_input_wrong_rung { actual } ->
      Printf.sprintf "tables: expected a catalog input, got %s"
        (render_rung actual)
  | Requalify_input_wrong_rung { qualifier; actual } ->
      Printf.sprintf "%s: expected a relation or row input, got %s"
        (requalify_prefix qualifier)
        (render_rung actual)
  | Requalify_repeated_column { qualifier; column } ->
      Printf.sprintf "%s: two attributes named %S; project or rename one"
        (requalify_prefix qualifier)
        column
  | Insert_source_wrong_rung { table_name; actual } ->
      Printf.sprintf "insert: into %S: expected a relation or row input, got %s"
        table_name (render_rung actual)
  | Restrict_input_wrong_rung { actual } ->
      Printf.sprintf "restrict: expected a relation input, got %s"
        (render_rung actual)
  | Project_input_wrong_rung { actual } ->
      Printf.sprintf "project: expected a relation input, got %s"
        (render_rung actual)
  | Exists_input_wrong_rung { actual } ->
      Printf.sprintf "exists: expected a relation input, got %s"
        (render_rung actual)
  | Exists_subquery_writes -> "exists: a subquery can't insert, create or drop"
  | Cross_product_input_wrong_rung { actual } ->
      Printf.sprintf "cross: expected a relation input, got %s"
        (render_rung actual)
  | Cross_product_shared_columns { columns } ->
      Printf.sprintf
        "cross: both sides have %s; use `as` to give one side another qualifier"
        (String.concat ", " (List.map (Printf.sprintf "%S") columns))
  | Create_table_source_wrong_rung { table_name; actual } ->
      Printf.sprintf "create: %S: expected a relation input, got %s" table_name
        (render_rung actual)
  | Ordering_operator_on_unordered_kind { operator; comparison_op; kind } ->
      Printf.sprintf "%s: ordering operator %s is not defined for %s" operator
        (render_comparison_op comparison_op)
        (Scalar.kind_to_string kind)

(* The bare names that appear more than once in [row_kind], each once, in
   order of first appearance. *)
let rec repeated_bare_names (row_kind : Row.kind) =
  match row_kind with
  | [] -> []
  | field :: rest ->
      let has_same_name (other : Row.field) = other.name = field.name in
      let others = List.filter (fun other -> not (has_same_name other)) rest in
      if List.exists has_same_name rest then
        field.name :: repeated_bare_names others
      else repeated_bare_names others

(* Check that no two of [source_row_kind]'s fields share a bare name, since
   insert matches columns by bare name. Emits one [Insert_repeated_column]
   per repeated name. *)
let check_insert_repeated_columns ~table_name ~(source_row_kind : Row.kind) :
    error list =
  List.map
    (fun column -> Insert_repeated_column { table_name; column })
    (repeated_bare_names source_row_kind)

(* Check that [source_row_kind]'s bare names are a permutation of
   [target_kind]'s. Emits a single [Insert_column_mismatch] carrying both
   halves of the symmetric difference, so the renderer can produce one
   combined message rather than splitting the report into two passes. *)
let check_insert_columns ~table_name ~(target_kind : Relation.kind)
    ~(source_row_kind : Row.kind) : error list =
  let target_column_names =
    List.map (fun (field : Row.field) -> field.name) target_kind.row_kind
  in
  let source_column_names =
    List.map (fun (field : Row.field) -> field.name) source_row_kind
  in
  let missing, extra =
    multiset_difference ~expected:target_column_names
      ~actual:source_column_names
  in
  if missing = [] && extra = [] then []
  else [ Insert_column_mismatch { table_name; missing; extra } ]

(* Check that each field in [source_row_kind] has the same scalar kind as
   the target column with the same bare name. Emits one
   [Insert_kind_mismatch] per mismatching column, in source row-order.

   Precondition: column names have already agreed via
   [check_insert_columns], so every source field has a matching target
   field. *)
let check_insert_value_kinds ~table_name ~(target_kind : Relation.kind)
    ~(source_row_kind : Row.kind) : error list =
  List.filter_map
    (fun (source_field : Row.field) ->
      let target_field =
        List.find
          (fun (field : Row.field) -> field.name = source_field.name)
          target_kind.row_kind
      in
      if source_field.kind = target_field.kind then None
      else
        Some
          (Insert_kind_mismatch
             {
               table_name;
               column = source_field.name;
               expected = target_field.kind;
               actual = source_field.kind;
             }))
    source_row_kind

(* Errors from matching [source_row_kind] against [target_kind] by bare
   name, qualifiers ignored: repeated bare names first, then the column set,
   then per-column kinds. Each check runs only when the one before it
   passed, since comparing mismatched names produces noise. *)
let check_insert_source_columns ~table_name ~target_kind ~source_row_kind =
  let repeated_errors =
    check_insert_repeated_columns ~table_name ~source_row_kind
  in
  if repeated_errors <> [] then repeated_errors
  else
    let column_errors =
      check_insert_columns ~table_name ~target_kind ~source_row_kind
    in
    if column_errors <> [] then column_errors
    else check_insert_value_kinds ~table_name ~target_kind ~source_row_kind

(* Fixed result kinds for the mutation and catalog-projecting operators,
   mirroring the values their evaluators hand back. Kept inline here so
   [kind_of] does not pull a dependency on [Physical]. *)
let insert_result_kind : Relation.kind =
  {
    row_kind =
      [ { name = "insert_count"; kind = Scalar.Int64; qualifier = None } ];
    refinements = [];
  }

let drop_table_result_kind : Relation.kind =
  {
    row_kind = [ { name = "dropped"; kind = Scalar.String; qualifier = None } ];
    refinements = [];
  }

let create_table_result_kind : Relation.kind =
  {
    row_kind = [ { name = "created"; kind = Scalar.String; qualifier = None } ];
    refinements = [];
  }

let tables_result_kind : Relation.kind =
  {
    row_kind = [ { name = "name"; kind = Scalar.String; qualifier = None } ];
    refinements = [];
  }

(* Whether [row_kind] has a column with [field]'s qualifier and name. *)
let has_same_column (row_kind : Row.kind) (field : Row.field) =
  List.exists
    (fun (candidate : Row.field) ->
      candidate.qualifier = field.qualifier && candidate.name = field.name)
    row_kind

(* A cross product's two sides must not share a column: the result would
   have two columns with the same qualifier and name, which no reference
   could tell apart. *)
let check_shared_columns ~left_row_kind ~right_row_kind =
  match List.filter (has_same_column left_row_kind) right_row_kind with
  | [] -> []
  | shared_fields ->
      [
        Cross_product_shared_columns
          { columns = List.map Row.format_field_name shared_fields };
      ]

let empty_relation_kind : Relation.kind = { row_kind = []; refinements = [] }

(* [row_kind] with every qualifier replaced by [qualifier], or [row_kind]
   unchanged when that would make two fields collide. [Requalify]'s own
   check reports the collision. *)
let requalify_or_keep ~qualifier row_kind =
  Result.value (Row.requalify_kind ~qualifier row_kind) ~default:row_kind

(* Best-effort static kind of the term [plan] hands its continuation, used
   by the walker to know what each operator's input is: a scalar, row,
   relation or catalog, or a type, along with its shape.

   Errors in the subtree are accepted: when an operator's kind cannot be
   computed cleanly (a [Requalify] that would make two fields collide, a
   [Project] referring to an unknown column, a [Scan] of a missing
   table), [term_kind_of] returns a degraded but well-shaped kind rather
   than raising, so the walker can still report any further errors below.
   The degraded kind is good enough for downstream column-lookup checks --
   any reference resolved against it will either match a real available
   column or surface its own [Unresolved_column] error.

   A [Requalify] over something other than a relation or row degrades to
   an empty relation, after reporting its own rung error. A [CrossProduct]
   whose sides share columns degrades by dropping the right side's
   copies, so later column lookups still find each column exactly once. *)
let rec term_kind_of ~(catalog : Catalog.kind) (plan : Logical.t) : Term.kind =
  match plan with
  | Scan { table } ->
      Relation
        (Option.value
           (List.assoc_opt table catalog.relation_kinds)
           ~default:empty_relation_kind)
  | Restrict { input; _ } -> Relation (relation_kind_of ~catalog input)
  | Project { input; columns } -> (
      try
        let projected_kind, _project_row =
          Projection.resolve (relation_kind_of ~catalog input) columns
        in
        Relation projected_kind
      with Failure _ -> Relation empty_relation_kind)
  | CrossProduct { left; right } ->
      let left_row_kind = (relation_kind_of ~catalog left).row_kind in
      let right_row_kind = (relation_kind_of ~catalog right).row_kind in
      let right_only_fields =
        List.filter
          (fun field -> not (has_same_column left_row_kind field))
          right_row_kind
      in
      Relation
        { row_kind = left_row_kind @ right_only_fields; refinements = [] }
  | Relation_literal { kind; rows = _ } -> Relation kind
  | Insert _ -> Relation insert_result_kind
  | Requalify { input; qualifier } -> (
      match term_kind_of ~catalog input with
      | Relation input_kind ->
          Relation
            {
              row_kind = requalify_or_keep ~qualifier input_kind.row_kind;
              refinements = input_kind.refinements;
            }
      | Row row_kind -> Row (requalify_or_keep ~qualifier row_kind)
      | Scalar _ | Catalog _ | Kind _ -> Relation empty_relation_kind)
  | Drop_table _ -> Relation drop_table_result_kind
  | Create_table _ -> Relation create_table_result_kind
  | Tables _ -> Relation tables_result_kind
  | Scalar_literal value -> Scalar (Scalar.kind_of value)
  | Row_literal { fields } -> Row (Row.kind_of_fields fields)
  | Catalog_source -> Catalog catalog
  | Relation_type_literal kind -> Kind (Relation kind)
  | Row_type_literal row_kind -> Kind (Row row_kind)
  | Type_op { input } -> Kind (term_kind_of ~catalog input)

(* The relation kind [plan] yields, or the empty kind when [plan] yields
   something other than a relation. The walker reports a non-relation
   input to a relational operator as a rung error, and the empty kind
   keeps an enclosing operator's checks from crashing: a [join] over a row
   derives its [Restrict]'s input kind through the [CrossProduct] whose
   left side is the row. *)
and relation_kind_of ~catalog plan : Relation.kind =
  match term_kind_of ~catalog plan with
  | Relation kind -> kind
  | Scalar _ | Row _ | Catalog _ | Kind _ -> empty_relation_kind

(* Static scalar kind of [expression] in [scope], the row kinds its names
   resolve against, innermost first. [None] when the kind cannot be
   determined cleanly (currently: an unresolved [Column] reference).
   [Compare] / [And] / [Or] / [Not] structurally return [Bool] regardless of
   whether their own validation passes, so kind-derivation for those nodes
   never cascades a [None] upward. *)
let expression_kind ~scope (expression : Logical.t Expression.t) :
    Scalar.kind option =
  match expression with
  | Literal value -> Some (Scalar.kind_of value)
  | Column reference -> (
      match Row.find_in_scope scope reference with
      | Ok { field; _ } -> Some field.kind
      | Error _ -> None)
  | Compare _ | And _ | Or _ | Not _ | Exists _ -> Some Scalar.Bool

(* Errors specific to a single [Compare] node: kind agreement between the
   two operand sub-expressions, then ordering-operator compatibility
   against the agreed kind. Skips the ordering check when the mismatch
   error has already fired, to avoid noise atop noise. *)
let check_compare ~operator ~scope ~left ~op ~right : error list =
  match (expression_kind ~scope left, expression_kind ~scope right) with
  | Some left_kind, Some right_kind when left_kind <> right_kind ->
      [ Compare_kind_mismatch { operator; left; left_kind; right; right_kind } ]
  | Some shared_kind, Some _
    when is_ordering_op op && not (is_ordered_kind shared_kind) ->
      [
        Ordering_operator_on_unordered_kind
          { operator; comparison_op = op; kind = shared_kind };
      ]
  | _ -> []

(* Check that a single operand of an [And] / [Or] / [Not] node has scalar
   kind [Bool]. Emits at most one [Boolean_operand_required]. When the
   operand's kind cannot be determined (currently: an unresolved [Column]),
   skips the check -- the unresolved-column error already covers it and
   speculating about the missing kind would be noise. *)
let check_boolean_operand ~operator ~logical_op ~scope operand : error list =
  match expression_kind ~scope operand with
  | Some Scalar.Bool | None -> []
  | Some operand_kind ->
      [
        Boolean_operand_required { operator; logical_op; operand; operand_kind };
      ]

(* Check that the top expression in a predicate position has scalar kind
   [Bool]. Emits at most one [Predicate_not_boolean]. As with
   {!check_boolean_operand}, an unknown kind (unresolved column at the top
   level) skips the check. *)
let check_predicate_kind ~operator ~scope expression : error list =
  match expression_kind ~scope expression with
  | Some Scalar.Bool | None -> []
  | Some actual_kind ->
      [ Predicate_not_boolean { operator; expression; actual_kind } ]

(* Walk a projection's result attributes, [result_row_kind], left-to-right,
   emitting one [Projection_duplicate_column] for every attribute beyond the
   first with the same qualifier and name. Checking the result rather than
   the references as written catches one attribute spelled two ways
   ([name, users.name]) and a rename onto another attribute
   ([id, name as id]), and allows one attribute under two names
   ([id, id as other]). *)
let check_duplicate_columns ~operator (result_row_kind : Row.kind) : error list
    =
  let rec walk seen errors = function
    | [] -> List.rev errors
    | (field : Row.field) :: rest ->
        let column_reference : Row.column_reference =
          { qualifier = field.qualifier; name = field.name }
        in
        if List.mem column_reference seen then
          walk seen
            (Projection_duplicate_column { operator; column_reference }
            :: errors)
            rest
        else walk (column_reference :: seen) errors rest
  in
  walk [] [] result_row_kind

(* For each column reference [references] holds, emit an [Unresolved_column]
   error when it does not resolve to exactly one field of [row_kind].
   [operator] becomes the error's user-facing prefix. Used for the bare
   column-reference lists projections carry. *)
let check_column_references ~operator ~row_kind references : error list =
  List.filter_map
    (fun reference ->
      match Row.find_field row_kind reference with
      | Ok _ -> None
      | Error _ ->
          Some
            (Unresolved_column
               { column_reference = reference; scope = [ row_kind ]; operator }))
    references

(* Walk one row of a [Relation_literal], pairing each cell's value with the
   declared kind's field at the same position and emitting one
   [Relation_literal_kind_mismatch] per cell whose scalar kind disagrees.
   [row_index] is quoted into each error so the user can locate the offending
   row in source order.

   Precondition: [row] has the same length as [row_kind]. Lower's
   alignment step has already established this; a length mismatch here
   would be an internal invariant violation. *)
let check_relation_literal_row ~row_index ~(row_kind : Row.kind)
    (row : Scalar.value list) : error list =
  List.mapi
    (fun column_index value ->
      let field = List.nth row_kind column_index in
      let actual_kind = Scalar.kind_of value in
      if actual_kind = field.kind then None
      else
        Some
          (Relation_literal_kind_mismatch
             {
               row_index;
               column = field.name;
               expected = field.kind;
               actual = actual_kind;
             }))
    row
  |> List.filter_map (fun result -> result)

(* Walk every row of a [Relation_literal] in source order, accumulating
   per-cell kind mismatches across all rows. *)
let check_relation_literal ~(kind : Relation.kind)
    ~(rows : Scalar.value list list) : error list =
  List.concat
    (List.mapi
       (fun row_index row ->
         check_relation_literal_row ~row_index ~row_kind:kind.row_kind row)
       rows)

(* Walk [items] left-to-right and return the names that appear more than
   once, in order of second appearance. The result has one entry per
   duplicate occurrence beyond the first, mirroring the per-occurrence
   error policy used elsewhere in this module. *)
let duplicates_in_order items =
  let rec walk seen duplicates = function
    | [] -> List.rev duplicates
    | item :: rest ->
        if List.mem item seen then walk seen (item :: duplicates) rest
        else walk (item :: seen) duplicates rest
  in
  walk [] [] items

(* Errors in a [Relation_literal]'s key: each key column that isn't a
   declared column, or else one error per key value that more than one row
   has, in order of first repeat. A literal with no key has no key errors.

   Precondition: every row has one value per declared column, as Lower
   guarantees. *)
let check_relation_literal_key ~(kind : Relation.kind)
    ~(rows : Scalar.value list list) : error list =
  let field_names =
    List.map (fun (field : Row.field) -> field.name) kind.row_kind
  in
  let key_names = Relation.primary_key_names kind in
  let unknown_key_names =
    List.filter (fun name -> not (List.mem name field_names)) key_names
  in
  let key_of row =
    let named_values = List.combine field_names row in
    List.map (fun name -> (name, List.assoc name named_values)) key_names
  in
  match (key_names, unknown_key_names) with
  | [], _ -> []
  | _, [] ->
      let add_if_new found key =
        if List.mem key found then found else found @ [ key ]
      in
      let repeated_keys =
        List.fold_left add_if_new []
          (duplicates_in_order (List.map key_of rows))
      in
      List.map (fun key -> Relation_literal_repeated_key { key }) repeated_keys
  | _, unknown ->
      List.map
        (fun column -> Relation_literal_unknown_key_column { column })
        unknown

(* Check that storage can key a table of [kind]: by a single [Int64] column.
   A key column named twice counts once, since that is reported as a
   duplicate. An unknown key column is reported elsewhere, so its kind isn't
   checked here. *)
let check_key_storable ~table_name (kind : Relation.kind) : error list =
  let add_if_new columns column =
    if List.mem column columns then columns else columns @ [ column ]
  in
  let columns =
    List.fold_left add_if_new [] (Relation.primary_key_names kind)
  in
  match columns with
  | [] -> []
  | [ column ] -> (
      match
        List.find_opt
          (fun (field : Row.field) -> field.name = column)
          kind.row_kind
      with
      | None | Some { kind = Int64; _ } -> []
      | Some field ->
          [
            Create_table_unsupported_key_kind
              { table_name; column; kind = field.kind };
          ])
  | columns ->
      (* TODO(composite-pk): accept a composite key once storage can hold
         one. *)
      [ Create_table_composite_key { table_name; columns } ]

(* Run the static-shape checks on the [kind] a create gives its new
   table, whether declared or taken from a seed source: non-empty fields;
   no two fields with the same bare name; a key; key columns drawn from the
   field list; no duplicate key columns; a key storage can hold. Errors
   accumulate so a kind with
   several flaws reports all of them in one pass. *)
let check_new_table_kind ~table_name (kind : Relation.kind) : error list =
  let field_names =
    List.map (fun (field : Row.field) -> field.name) kind.row_kind
  in
  let no_fields_errors =
    if field_names = [] then [ Create_table_no_fields { table_name } ] else []
  in
  let repeated_column_errors =
    List.map
      (fun column -> Create_table_repeated_column { table_name; column })
      (repeated_bare_names kind.row_kind)
  in
  let primary_key = Relation.primary_key_names kind in
  let no_key_errors =
    if primary_key = [] then [ Create_table_no_key { table_name } ] else []
  in
  (* Skip the PK-membership check when the field list is empty: every PK
     column would trivially be "unknown", which is just noise atop the
     no-fields error. *)
  let primary_key_unknown_errors =
    if field_names = [] then []
    else
      List.filter_map
        (fun column ->
          if List.mem column field_names then None
          else
            Some
              (Create_table_primary_key_unknown_column { table_name; column }))
        primary_key
  in
  let primary_key_duplicate_errors =
    List.map
      (fun column ->
        Create_table_primary_key_duplicate_column { table_name; column })
      (duplicates_in_order primary_key)
  in
  no_fields_errors @ repeated_column_errors @ no_key_errors
  @ primary_key_unknown_errors @ primary_key_duplicate_errors
  @ check_key_storable ~table_name kind

(* Which rung [plan] sits at: a relation, a row, a catalog, and so on. Used
   by the operator-shape preconditions to know whether an operator's input
   is the right kind of value. *)
let rung_of ~catalog plan : rung =
  match term_kind_of ~catalog plan with
  | Scalar _ -> Scalar
  | Row _ -> Row
  | Relation _ -> Relation
  | Catalog _ -> Catalog
  | Kind _ -> Kind

(* Errors specific to an [Insert] node: the target table's existence, then
   the source's columns matched against the target's by bare name. The
   column checks run only when [is_source_clean], since a source with
   errors of its own has a degraded kind that would produce false
   mismatches, and only for a relation or row source, since any other rung
   has already been reported as a rung error. *)
let check_insert ~(catalog : Catalog.kind) ~table ~(source : Logical.t)
    ~is_source_clean : error list =
  match List.assoc_opt table catalog.relation_kinds with
  | None -> [ Unknown_table { operator = "insert"; table_name = table } ]
  | Some target_kind -> (
      let check_source_row_kind source_row_kind =
        if is_source_clean then
          check_insert_source_columns ~table_name:table ~target_kind
            ~source_row_kind
        else []
      in
      match term_kind_of ~catalog source with
      | Relation source_kind -> check_source_row_kind source_kind.row_kind
      | Row source_row_kind -> check_source_row_kind source_row_kind
      | Scalar _ | Catalog _ | Kind _ -> [])

(* Post-order walk: gather errors from each subtree, then add any errors
   contributed by the operator itself. [enclosing] holds the row kinds around
   [plan], innermost first, when [plan] is a subquery; names in [plan]'s
   predicates can resolve against them. *)
let rec collect_errors ~(catalog : Catalog.kind) ~enclosing (plan : Logical.t) :
    error list =
  match plan with
  | Scan { table } -> (
      match List.assoc_opt table catalog.relation_kinds with
      | Some _ -> []
      | None -> [ Unknown_table { operator = "scan"; table_name = table } ])
  | Relation_literal { kind; rows } ->
      check_relation_literal ~kind ~rows
      @ check_relation_literal_key ~kind ~rows
  | Scalar_literal _ | Row_literal _ | Relation_type_literal _
  | Row_type_literal _ | Drop_table _ | Catalog_source ->
      []
  | Type_op { input } -> collect_errors ~catalog ~enclosing input
  | Create_table { table_name; source } ->
      let source_errors = collect_errors ~catalog ~enclosing source in
      (* The new table's kind is a relation source's own kind, or the kind a
         relation type source stands for. A source with errors of its own
         has a degraded kind, so checking it would report false errors. *)
      let create_errors =
        match term_kind_of ~catalog source with
        | Relation new_table_kind | Kind (Relation new_table_kind) ->
            if source_errors = [] then
              check_new_table_kind ~table_name new_table_kind
            else []
        | Kind (Row _) -> [ Create_table_row_type_source { table_name } ]
        | Scalar _ | Row _ | Catalog _ | Kind _ ->
            [
              Create_table_source_wrong_rung
                { table_name; actual = rung_of ~catalog source };
            ]
      in
      source_errors @ create_errors
  | Tables { input } ->
      let input_errors = collect_errors ~catalog ~enclosing input in
      let rung_errors =
        match rung_of ~catalog input with
        | Catalog -> []
        | actual -> [ Tables_input_wrong_rung { actual } ]
      in
      input_errors @ rung_errors
  | Requalify { input; qualifier } ->
      let input_errors = collect_errors ~catalog ~enclosing input in
      (* Every field takes the same qualifier, so two fields collide exactly
         when they share a bare name. *)
      let repeated_column_errors row_kind =
        List.map
          (fun column -> Requalify_repeated_column { qualifier; column })
          (repeated_bare_names row_kind)
      in
      let requalify_errors =
        match term_kind_of ~catalog input with
        | Relation input_kind -> repeated_column_errors input_kind.row_kind
        | Row row_kind -> repeated_column_errors row_kind
        | Scalar _ | Catalog _ | Kind _ ->
            [
              Requalify_input_wrong_rung
                { qualifier; actual = rung_of ~catalog input };
            ]
      in
      input_errors @ requalify_errors
  | Project { input; columns } -> (
      let input_errors = collect_errors ~catalog ~enclosing input in
      match rung_of ~catalog input with
      | Relation ->
          let input_kind = relation_kind_of ~catalog input in
          let column_errors =
            check_column_references ~operator:"project"
              ~row_kind:input_kind.row_kind
              (Projection.references columns)
          in
          (* [Projection.resolve] needs every reference to resolve, so the
             result is only checked for duplicates when they all do. *)
          let duplicate_errors =
            if column_errors <> [] then []
            else
              let result_kind, _project_row =
                Projection.resolve input_kind columns
              in
              check_duplicate_columns ~operator:"project" result_kind.row_kind
          in
          input_errors @ column_errors @ duplicate_errors
      | actual -> input_errors @ [ Project_input_wrong_rung { actual } ])
  | Restrict { input; predicate } -> (
      let input_errors = collect_errors ~catalog ~enclosing input in
      match rung_of ~catalog input with
      | Relation ->
          let scope = (relation_kind_of ~catalog input).row_kind :: enclosing in
          let predicate_errors =
            check_expression ~catalog ~operator:"restrict" ~scope predicate
          in
          let predicate_kind_errors =
            check_predicate_kind ~operator:"restrict" ~scope predicate
          in
          input_errors @ predicate_errors @ predicate_kind_errors
      | actual -> input_errors @ [ Restrict_input_wrong_rung { actual } ])
  | CrossProduct { left; right } ->
      let rung_errors =
        match rung_of ~catalog left with
        | Relation -> []
        | actual -> [ Cross_product_input_wrong_rung { actual } ]
      in
      let shared_column_errors =
        check_shared_columns
          ~left_row_kind:(relation_kind_of ~catalog left).row_kind
          ~right_row_kind:(relation_kind_of ~catalog right).row_kind
      in
      collect_errors ~catalog ~enclosing left
      @ collect_errors ~catalog ~enclosing right
      @ rung_errors @ shared_column_errors
  | Insert { table; source } ->
      let source_errors = collect_errors ~catalog ~enclosing source in
      let rung_errors =
        match rung_of ~catalog source with
        | Relation | Row -> []
        | actual -> [ Insert_source_wrong_rung { table_name = table; actual } ]
      in
      let insert_errors =
        check_insert ~catalog ~table ~source
          ~is_source_clean:(source_errors = [])
      in
      source_errors @ rung_errors @ insert_errors

(* Walk [expression] once, accumulating every typecheck error it carries.
   Covers unresolved column references at every [Column] node, per-[Compare]
   kind and ordering checks, [And] / [Or] / [Not] operand-kind checks, and
   each subquery, checked as a plan whose enclosing rows are [scope].
   [operator] becomes the user-facing prefix on every error emitted by this
   walk. [scope] is the row kinds names resolve against, innermost first. *)
and check_expression ~catalog ~operator ~scope
    (expression : Logical.t Expression.t) : error list =
  let check_expression = check_expression ~catalog ~operator ~scope in
  match expression with
  | Literal _ -> []
  | Column reference -> (
      match Row.find_in_scope scope reference with
      | Ok _ -> []
      | Error _ ->
          [
            Unresolved_column { column_reference = reference; scope; operator };
          ])
  | Compare { left; op; right } ->
      let left_errors = check_expression left in
      let right_errors = check_expression right in
      let compare_errors = check_compare ~operator ~scope ~left ~op ~right in
      left_errors @ right_errors @ compare_errors
  | And (left, right) ->
      check_expression left @ check_expression right
      @ check_boolean_operand ~operator ~logical_op:"and" ~scope left
      @ check_boolean_operand ~operator ~logical_op:"and" ~scope right
  | Or (left, right) ->
      check_expression left @ check_expression right
      @ check_boolean_operand ~operator ~logical_op:"or" ~scope left
      @ check_boolean_operand ~operator ~logical_op:"or" ~scope right
  | Not operand ->
      check_expression operand
      @ check_boolean_operand ~operator ~logical_op:"not" ~scope operand
  | Exists subquery -> check_subquery ~catalog ~enclosing:scope subquery

(* Errors in an [exists]'s [subquery]: its own errors, checked with
   [enclosing] as the rows around it, then whether it yields a relation and
   whether it writes. *)
and check_subquery ~catalog ~enclosing subquery : error list =
  let subquery_errors = collect_errors ~catalog ~enclosing subquery in
  let rung_errors =
    match rung_of ~catalog subquery with
    | Relation -> []
    | actual -> [ Exists_input_wrong_rung { actual } ]
  in
  let write_errors =
    match Logical.required_access subquery with
    | `Read -> []
    | `Write -> [ Exists_subquery_writes ]
  in
  subquery_errors @ rung_errors @ write_errors

let typecheck ~catalog plan =
  match collect_errors ~catalog ~enclosing:[] plan with
  | [] -> Ok plan
  | errors -> Error errors
