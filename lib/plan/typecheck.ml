open Dovetail_core
open Typecheck_error

type rung = Plan_kind.rung = Scalar | Row | Relation | Catalog | Kind
type error = Typecheck_error.t

let render = Typecheck_error.render

(* Whether [operator] compares by order rather than by equality. Ordering
   operators have a meaningful result only on kinds with a natural order. *)
let is_ordering_operator : Expression.comparison_operator -> bool = function
  | Less | LessEqual | Greater | GreaterEqual -> true
  | Equal | NotEqual -> false

let is_ordered_kind : Scalar.kind -> bool = function
  | Int64 | String -> true
  | Bool -> false

(* A cross product's two sides must not share a column: the result would
   have two columns with the same qualifier and name, which no reference
   could tell apart. *)
let check_shared_columns ~left_row_kind ~right_row_kind =
  match
    List.filter (Plan_kind.has_same_column left_row_kind) right_row_kind
  with
  | [] -> []
  | shared_fields ->
      [
        Cross_product_shared_columns
          { columns = List.map Row.format_field_name shared_fields };
      ]

(* Static scalar kind of [expression] in [scope], the row kinds its names
   resolve against, innermost first. [None] when the kind cannot be
   determined cleanly (currently: an unresolved [Column] reference).
   [Compare] / [And] / [Or] / [Not] structurally return [Bool] regardless of
   whether their own validation passes, so kind-derivation for those nodes
   never cascades a [None] upward. An [Only]'s kind is its subquery's single
   attribute's, looked up in [catalog], and [None] when the subquery doesn't
   have exactly one attribute. A subquery that writes is an error reported on
   its own, and its result kind, such as [drop]'s [dropped], isn't a value
   the query meant to read, so its kind is [None] too. *)
let expression_kind ~catalog ~scope (expression : Logical.t Expression.t) :
    Scalar.kind option =
  match expression with
  | Literal value -> Some (Scalar.kind_of value)
  | Column reference -> (
      match Row.find_in_scope scope reference with
      | Ok { field; _ } -> Some field.kind
      | Error _ -> None)
  | Compare _ | And _ | Or _ | Not _ | Exists _ | In _ -> Some Scalar.Bool
  | Only subquery -> (
      match
        ( Logical.required_access subquery,
          (Plan_kind.derive_relation ~catalog subquery).row_kind )
      with
      | `Read, [ attribute ] -> Some attribute.kind
      | `Read, _ | `Write, _ -> None)

(* Errors specific to a single [Compare] node: kind agreement between the
   two operand sub-expressions, then ordering-operator compatibility
   against the agreed kind. Skips the ordering check when the mismatch
   error has already fired, to avoid noise atop noise. *)
let check_compare ~catalog ~operator ~scope ~left ~comparison_operator ~right :
    error list =
  match
    (expression_kind ~catalog ~scope left, expression_kind ~catalog ~scope right)
  with
  | Some left_kind, Some right_kind when left_kind <> right_kind ->
      [ Compare_kind_mismatch { operator; left; left_kind; right; right_kind } ]
  | Some shared_kind, Some _
    when is_ordering_operator comparison_operator
         && not (is_ordered_kind shared_kind) ->
      [
        Ordering_operator_on_unordered_kind
          { operator; comparison_operator; kind = shared_kind };
      ]
  | _ -> []

(* Check that a single operand of an [And] / [Or] / [Not] node has scalar
   kind [Bool]. Emits at most one [Boolean_operand_required]. When the
   operand's kind cannot be determined (currently: an unresolved [Column]),
   skips the check -- the unresolved-column error already covers it and
   speculating about the missing kind would be noise. *)
let check_boolean_operand ~catalog ~operator ~logical_operator ~scope operand :
    error list =
  match expression_kind ~catalog ~scope operand with
  | Some Scalar.Bool | None -> []
  | Some operand_kind ->
      [
        Boolean_operand_required
          { operator; logical_operator; operand; operand_kind };
      ]

(* Check that the top expression in a predicate position has scalar kind
   [Bool]. Emits at most one [Predicate_not_boolean]. As with
   {!check_boolean_operand}, an unknown kind (unresolved column at the top
   level) skips the check. *)
let check_predicate_kind ~catalog ~operator ~scope expression : error list =
  match expression_kind ~catalog ~scope expression with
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
      Relation_kind_check.check_relation_literal ~kind ~rows
  | Scalar_literal _ | Row_literal _ | Relation_type_literal _
  | Row_type_literal _ | Catalog_source ->
      []
  | Drop_table { table_name } ->
      if List.mem_assoc table_name catalog.relation_kinds then []
      else [ Drop_table_unknown { table_name } ]
  | Type_op { input } -> collect_errors ~catalog ~enclosing input
  | Create_table { table_name; source } ->
      let source_errors = collect_errors ~catalog ~enclosing source in
      let existing_table_errors =
        if List.mem_assoc table_name catalog.relation_kinds then
          [ Create_table_already_exists { table_name } ]
        else []
      in
      (* The new table's kind is a relation source's own kind, or the kind a
         relation type source stands for. A source with errors of its own
         has a degraded kind, so checking it would report false errors. *)
      let create_errors =
        match Plan_kind.derive ~catalog source with
        | Relation new_table_kind | Kind (Relation new_table_kind) ->
            if source_errors = [] then
              Relation_kind_check.check_new_table_kind ~table_name
                new_table_kind
            else []
        | Kind (Row _) -> [ Create_table_row_type_source { table_name } ]
        | Scalar _ | Row _ | Catalog _ | Kind _ ->
            [
              Create_table_source_wrong_rung
                { table_name; actual = Plan_kind.classify ~catalog source };
            ]
      in
      source_errors @ existing_table_errors @ create_errors
  | Tables { input } ->
      let input_errors = collect_errors ~catalog ~enclosing input in
      let rung_errors =
        match Plan_kind.classify ~catalog input with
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
          (Row.repeated_bare_names row_kind)
      in
      let requalify_errors =
        match Plan_kind.derive ~catalog input with
        | Relation input_kind -> repeated_column_errors input_kind.row_kind
        | Row row_kind -> repeated_column_errors row_kind
        | Scalar _ | Catalog _ | Kind _ ->
            [
              Requalify_input_wrong_rung
                { qualifier; actual = Plan_kind.classify ~catalog input };
            ]
      in
      input_errors @ requalify_errors
  (* Restrict and Project check names against their input's kind, which is
     degraded when the input has errors of its own, so they check nothing
     further then. *)
  | Project { input; columns } -> (
      let input_errors = collect_errors ~catalog ~enclosing input in
      match Plan_kind.classify ~catalog input with
      | _ when input_errors <> [] -> input_errors
      | Relation ->
          let input_kind = Plan_kind.derive_relation ~catalog input in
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
      match Plan_kind.classify ~catalog input with
      | _ when input_errors <> [] -> input_errors
      | Relation ->
          let scope =
            (Plan_kind.derive_relation ~catalog input).row_kind :: enclosing
          in
          let predicate_errors =
            check_expression ~catalog ~operator:"restrict" ~scope predicate
          in
          let predicate_kind_errors =
            check_predicate_kind ~catalog ~operator:"restrict" ~scope predicate
          in
          input_errors @ predicate_errors @ predicate_kind_errors
      | actual -> input_errors @ [ Restrict_input_wrong_rung { actual } ])
  | CrossProduct { left; right } ->
      let rung_errors side =
        match Plan_kind.classify ~catalog side with
        | Relation -> []
        | actual -> [ Cross_product_input_wrong_rung { actual } ]
      in
      let shared_column_errors =
        check_shared_columns
          ~left_row_kind:(Plan_kind.derive_relation ~catalog left).row_kind
          ~right_row_kind:(Plan_kind.derive_relation ~catalog right).row_kind
      in
      collect_errors ~catalog ~enclosing left
      @ collect_errors ~catalog ~enclosing right
      @ rung_errors left @ rung_errors right @ shared_column_errors
  | Insert { table; source } ->
      let source_errors = collect_errors ~catalog ~enclosing source in
      let rung_errors =
        match Plan_kind.classify ~catalog source with
        | Relation | Row -> []
        | actual -> [ Insert_source_wrong_rung { table_name = table; actual } ]
      in
      let insert_errors =
        Insert_check.check ~catalog ~table ~source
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
  let check_boolean_operand = check_boolean_operand ~catalog ~operator ~scope in
  match expression with
  | Literal _ -> []
  | Column reference -> (
      match Row.find_in_scope scope reference with
      | Ok _ -> []
      | Error _ ->
          [
            Unresolved_column { column_reference = reference; scope; operator };
          ])
  | Compare { left; operator = comparison_operator; right } ->
      let left_errors = check_expression left in
      let right_errors = check_expression right in
      let compare_errors =
        check_compare ~catalog ~operator ~scope ~left ~comparison_operator
          ~right
      in
      left_errors @ right_errors @ compare_errors
  | And (left, right) ->
      check_expression left @ check_expression right
      @ check_boolean_operand ~logical_operator:"and" left
      @ check_boolean_operand ~logical_operator:"and" right
  | Or (left, right) ->
      check_expression left @ check_expression right
      @ check_boolean_operand ~logical_operator:"or" left
      @ check_boolean_operand ~logical_operator:"or" right
  | Not operand ->
      check_expression operand
      @ check_boolean_operand ~logical_operator:"not" operand
  | Exists subquery ->
      check_subquery ~catalog ~enclosing:scope ~function_name:"exists" subquery
  | In { value; subquery } -> (
      let value_errors = check_expression value in
      match
        check_subquery ~catalog ~enclosing:scope ~function_name:"in" subquery
      with
      | [] -> value_errors @ check_in_attribute ~catalog ~scope ~value subquery
      | subquery_errors -> value_errors @ subquery_errors)
  | Only subquery -> (
      match
        check_subquery ~catalog ~enclosing:scope ~function_name:"only" subquery
      with
      | [] -> check_only_attribute ~catalog subquery
      | subquery_errors -> subquery_errors)

(* Errors in a [subquery] held by the function [function_name]: its own
   errors, checked with [enclosing] as the rows around it, then whether it
   yields a relation and whether it writes. *)
and check_subquery ~catalog ~enclosing ~function_name subquery : error list =
  let subquery_errors = collect_errors ~catalog ~enclosing subquery in
  let rung_errors =
    match Plan_kind.classify ~catalog subquery with
    | Relation -> []
    | actual -> [ Subquery_wrong_rung { function_name; actual } ]
  in
  let write_errors =
    match Logical.required_access subquery with
    | `Read -> []
    | `Write -> [ Subquery_writes { function_name } ]
  in
  subquery_errors @ rung_errors @ write_errors

(* Errors in what an [in] looks through: its [subquery] must have exactly one
   attribute, of the same kind as [value]. The subquery must already be free
   of errors, so its kind is the real one. A [value] of unknown kind has been
   reported already, so only the attribute count is checked then. *)
and check_in_attribute ~catalog ~scope ~value subquery : error list =
  match (Plan_kind.derive_relation ~catalog subquery).row_kind with
  | [ attribute ] -> (
      match expression_kind ~catalog ~scope value with
      | Some value_kind when value_kind <> attribute.kind ->
          [
            In_kind_mismatch
              {
                value;
                value_kind;
                attribute = attribute.name;
                attribute_kind = attribute.kind;
              };
          ]
      | Some _ | None -> [])
  | attributes ->
      [
        Subquery_attribute_count
          { function_name = "in"; count = List.length attributes };
      ]

(* Errors in what an [only] reads its value from: its [subquery] must have
   exactly one attribute. The subquery must already be free of errors, so
   its kind is the real one. *)
and check_only_attribute ~catalog subquery : error list =
  match (Plan_kind.derive_relation ~catalog subquery).row_kind with
  | [ _ ] -> []
  | attributes ->
      [
        Subquery_attribute_count
          { function_name = "only"; count = List.length attributes };
      ]

let typecheck ~catalog plan =
  match collect_errors ~catalog ~enclosing:[] plan with
  | [] -> Ok plan
  | errors -> Error errors
