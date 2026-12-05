open Dovetail_core
open Typecheck_error

type rung = Plan_kind.rung = Scalar | Row | Relation | Kind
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

(* Errors specific to a single [Compare] node: kind agreement between the
   two operand sub-expressions, then ordering-operator compatibility
   against the agreed kind. Skips the ordering check when the mismatch
   error has already fired, to avoid noise atop noise. *)
let check_compare ~catalog ~operator ~scope ~left ~comparison_operator ~right :
    error list =
  match
    ( Plan_kind.expression_kind ~catalog ~scope left,
      Plan_kind.expression_kind ~catalog ~scope right )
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
   operand's kind cannot be determined, such as for an unresolved [Column],
   skips the check: another error already covers the operand, and
   speculating about the missing kind would be noise. *)
let check_boolean_operand ~catalog ~operator ~logical_operator ~scope operand :
    error list =
  match Plan_kind.expression_kind ~catalog ~scope operand with
  | Some Scalar.Bool | None -> []
  | Some operand_kind ->
      [
        Boolean_operand_required
          { operator; logical_operator; operand; operand_kind };
      ]

(* Check that the top expression in a predicate position has scalar kind
   [Bool]. Emits at most one [Predicate_not_boolean]. As with
   {!check_boolean_operand}, an unknown kind skips the check. *)
let check_predicate_kind ~catalog ~operator ~scope expression : error list =
  match Plan_kind.expression_kind ~catalog ~scope expression with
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

(* Errors in projecting [columns] from a relation of kind [input_kind]: each
   column must resolve, and the result must not repeat an attribute.
   [Projection.resolve] needs every reference to resolve, so the result is
   only checked for repeats when they all do. *)
let check_project ~(input_kind : Relation.kind) columns : error list =
  match
    check_column_references ~operator:"project" ~row_kind:input_kind.row_kind
      (Projection.references columns)
  with
  | _ :: _ as column_errors -> column_errors
  | [] ->
      let result_kind, _project_row = Projection.resolve input_kind columns in
      check_duplicate_columns ~operator:"project" result_kind.row_kind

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
  | Row_literal _ | Relation_type_literal _ | Row_type_literal _ | Tables -> []
  (* Evaluation reads a whole query that is an expression outside any row,
     so no names are in scope. *)
  | Expression expression ->
      check_expression ~catalog ~operator:"query" ~scope:[] expression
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
        | (Scalar _ | Row _ | Kind _) as source_kind ->
            [
              Create_table_source_wrong_rung
                { table_name; actual = Plan_kind.rung_of source_kind };
            ]
      in
      source_errors @ existing_table_errors @ create_errors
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
        | (Scalar _ | Kind _) as input_kind ->
            [
              Requalify_input_wrong_rung
                { qualifier; actual = Plan_kind.rung_of input_kind };
            ]
      in
      input_errors @ requalify_errors
  (* Restrict and Project check names against their input's kind, which is
     degraded when the input has errors of its own, so they check nothing
     further then. *)
  | Project { input; columns } -> (
      match collect_errors ~catalog ~enclosing input with
      | _ :: _ as input_errors -> input_errors
      | [] -> (
          match Plan_kind.derive ~catalog input with
          | Relation input_kind -> check_project ~input_kind columns
          | input_kind ->
              [
                Project_input_wrong_rung
                  { actual = Plan_kind.rung_of input_kind };
              ]))
  | Restrict { input; predicate } -> (
      match collect_errors ~catalog ~enclosing input with
      | _ :: _ as input_errors -> input_errors
      | [] -> (
          match Plan_kind.derive ~catalog input with
          | Relation input_kind ->
              let scope = input_kind.row_kind :: enclosing in
              check_expression ~catalog ~operator:"restrict" ~scope predicate
              @ check_predicate_kind ~catalog ~operator:"restrict" ~scope
                  predicate
          | input_kind ->
              [
                Restrict_input_wrong_rung
                  { actual = Plan_kind.rung_of input_kind };
              ]))
  | CrossProduct { left; right } ->
      let left_kind = Plan_kind.derive ~catalog left in
      let right_kind = Plan_kind.derive ~catalog right in
      let rung_errors : Term.kind -> error list = function
        | Relation _ -> []
        | side_kind ->
            [
              Cross_product_input_wrong_rung
                { actual = Plan_kind.rung_of side_kind };
            ]
      in
      let shared_column_errors =
        match (left_kind, right_kind) with
        | Relation left_relation_kind, Relation right_relation_kind ->
            check_shared_columns ~left_row_kind:left_relation_kind.row_kind
              ~right_row_kind:right_relation_kind.row_kind
        | _ -> []
      in
      collect_errors ~catalog ~enclosing left
      @ collect_errors ~catalog ~enclosing right
      @ rung_errors left_kind @ rung_errors right_kind @ shared_column_errors
  | Insert { table; source } ->
      let source_errors = collect_errors ~catalog ~enclosing source in
      let rung_errors =
        match Plan_kind.derive ~catalog source with
        | Relation _ | Row _ -> []
        | source_kind ->
            [
              Insert_source_wrong_rung
                { table_name = table; actual = Plan_kind.rung_of source_kind };
            ]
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
    match Plan_kind.derive ~catalog subquery with
    | Relation _ -> []
    | subquery_kind ->
        [
          Subquery_wrong_rung
            { function_name; actual = Plan_kind.rung_of subquery_kind };
        ]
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
      match Plan_kind.expression_kind ~catalog ~scope value with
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
