open Dovetail_core
open Typecheck_error

type error = Typecheck_error.t

let render = Typecheck_error.render

(* Whether [operator] compares by order rather than by equality. Ordering
   operators have a meaningful result only on kinds with a natural order. An
   optional kind has none, since any place for a missing value in the order
   would be a guess. *)
let is_ordering_operator : Expression.comparison_operator -> bool = function
  | Less | Less_equal | Greater | Greater_equal -> true
  | Equal | Not_equal -> false

let is_ordered_kind : Scalar.kind -> bool = function
  | Int64 | String -> true
  | Bool | Optional _ -> false

(* A cross product's two sides must not share an attribute: the result would
   have two attributes with the same qualifier and name, which no reference
   could tell apart. [operator] becomes the error's user-facing prefix. *)
let check_shared_attributes ~operator ~left_row_kind ~right_row_kind =
  match
    List.filter (Plan_kind.has_same_attribute left_row_kind) right_row_kind
  with
  | [] -> []
  | shared_attributes ->
      [
        Cross_product_shared_attributes
          {
            operator;
            attributes = List.map Row.format_attribute_name shared_attributes;
          };
      ]

(* An ordering error when [comparison_operator] orders and one of [kinds]
   has no order, naming the first such kind. *)
let check_ordering ~operator ~comparison_operator kinds : error list =
  if not (is_ordering_operator comparison_operator) then []
  else
    match List.find_opt (fun kind -> not (is_ordered_kind kind)) kinds with
    | Some kind ->
        [
          Ordering_operator_on_unordered_kind
            { operator; comparison_operator; kind };
        ]
    | None -> []

(* Errors in comparing [none] with [expression], of kind [kind]: the
   comparison is only meaningful when [kind] is optional, and an ordering
   operator is then still an error, as for any optional kind. *)
let check_compare_with_none ~operator ~comparison_operator ~expression kind :
    error list =
  match (kind : Scalar.kind) with
  | Optional _ -> check_ordering ~operator ~comparison_operator [ kind ]
  | Int64 | String | Bool ->
      [ Compare_present_with_none { operator; expression; kind } ]

(* Errors specific to a single [Compare] node: whether the two operand
   sub-expressions' kinds can be compared, then, for an ordering operator,
   whether both kinds have an order. Reports the first side without one.
   Skips the ordering check when the mismatch error has already fired, to
   avoid noise atop noise. A [none] takes its kind from the other side, so
   that side must be optional, and two [none]s have no kind between them. *)
let check_compare ~catalog ~operator ~scope ~left ~comparison_operator ~right :
    error list =
  match
    ( Plan_kind.expression_kind ~catalog ~scope left,
      Plan_kind.expression_kind ~catalog ~scope right )
  with
  | Unknown, _ | _, Unknown -> []
  | Untyped_none, Untyped_none -> [ None_needs_a_type { operator } ]
  | Untyped_none, Of_kind kind ->
      check_compare_with_none ~operator ~comparison_operator ~expression:right
        kind
  | Of_kind kind, Untyped_none ->
      check_compare_with_none ~operator ~comparison_operator ~expression:left
        kind
  | Of_kind left_kind, Of_kind right_kind ->
      if Scalar.comparable left_kind right_kind then
        check_ordering ~operator ~comparison_operator [ left_kind; right_kind ]
      else
        [
          Compare_kind_mismatch { operator; left; left_kind; right; right_kind };
        ]

(* Errors specific to a single [value ?? default] node: [value] must be
   optional, and [default] must fit it, by being of the same kind, that kind
   made optional, or [none]. A side of unknown kind has been reported
   already. *)
let check_default ~catalog ~operator ~scope ~value ~default : error list =
  match
    ( Plan_kind.expression_kind ~catalog ~scope value,
      Plan_kind.expression_kind ~catalog ~scope default )
  with
  | Unknown, _ | _, Unknown -> []
  | Untyped_none, _ -> [ Default_for_none { operator } ]
  | Of_kind (Optional _), Untyped_none -> []
  | Of_kind (Optional _ as value_kind), Of_kind default_kind ->
      if Scalar.accepts ~expected:value_kind default_kind then []
      else
        [
          Default_kind_mismatch
            { operator; value; value_kind; default; default_kind };
        ]
  | Of_kind kind, _ -> [ Default_for_present_value { operator; value; kind } ]

(* Check that a single operand of an [And] / [Or] / [Not] node has scalar
   kind [Bool]. Emits at most one [Boolean_operand_required], or
   [None_needs_a_type] for a bare [none]. When the operand's kind cannot be
   determined, such as for an unresolved [Attribute], skips the check: another
   error already covers the operand, and speculating about the missing kind
   would be noise. *)
let check_boolean_operand ~catalog ~operator ~logical_operator ~scope operand :
    error list =
  match Plan_kind.expression_kind ~catalog ~scope operand with
  | Of_kind Scalar.Bool | Unknown -> []
  | Untyped_none -> [ None_needs_a_type { operator } ]
  | Of_kind operand_kind ->
      [
        Boolean_operand_required
          { operator; logical_operator; operand; operand_kind };
      ]

(* Check that the top expression in a predicate position has scalar kind
   [Bool]. Emits at most one error. As with {!check_boolean_operand}, an
   unknown kind skips the check. A [bool?] isn't [Bool], so it's not a
   predicate. *)
let check_predicate_kind ~catalog ~operator ~scope expression : error list =
  match Plan_kind.expression_kind ~catalog ~scope expression with
  | Of_kind Scalar.Bool | Unknown -> []
  | Untyped_none -> [ None_needs_a_type { operator } ]
  | Of_kind actual_kind ->
      [ Predicate_not_boolean { operator; expression; actual_kind } ]

(* A whole query that is a bare [none] has nothing to give it a kind. *)
let check_whole_query_kind ~catalog expression : error list =
  match Plan_kind.expression_kind ~catalog ~scope:[] expression with
  | Untyped_none -> [ None_needs_a_type { operator = "expression" } ]
  | Of_kind _ | Unknown -> []

(* Walk a projection's result attributes, [result_row_kind], left-to-right,
   emitting one [Projection_repeated_attribute] for every attribute beyond the
   first with the same qualifier and name. Checking the result rather than
   the references as written catches one attribute spelled two ways
   ([name, users.name]) and a rename onto another attribute
   ([id, name as id]), and allows one attribute under two names
   ([id, id as other]). *)
let check_duplicate_attributes ~operator (result_row_kind : Row.kind) :
    error list =
  List.map
    (fun attribute_reference ->
      Projection_repeated_attribute { operator; attribute_reference })
    (Repeats.find (List.map Row.reference_of_attribute result_row_kind))

(* For each attribute reference [references] holds, emit an
   [Unresolved_attribute] error when it does not resolve to exactly one
   attribute of [row_kind]. [operator] becomes the error's user-facing
   prefix. Used for the bare attribute-reference lists projections carry. *)
let check_attribute_references ~operator ~row_kind references : error list =
  List.filter_map
    (fun reference ->
      match Row.find_attribute row_kind reference with
      | Ok _ -> None
      | Error _ ->
          Some
            (Unresolved_attribute
               {
                 attribute_reference = reference;
                 scope = [ row_kind ];
                 operator;
               }))
    references

(* Errors in projecting [entries] from a relation of kind [input_kind]: each
   qualifier asked for in full must match an attribute, each attribute must
   resolve, and the result must not repeat an attribute. [operator] becomes
   the errors' user-facing prefix. [Projection.result_kind] needs every
   reference to resolve, so the result is only checked for repeats when they
   all do. *)
let check_project ~operator ~(input_kind : Relation.kind) entries : error list =
  let qualifier_errors =
    List.map
      (fun qualifier -> Projection_unmatched_qualifier { operator; qualifier })
      (Projection.unmatched_qualifiers input_kind.row_kind entries)
  in
  let attributes = Projection.expand input_kind.row_kind entries in
  match
    qualifier_errors
    @ check_attribute_references ~operator ~row_kind:input_kind.row_kind
        (Projection.references attributes)
  with
  | _ :: _ as errors -> errors
  | [] ->
      let result_kind = Projection.result_kind input_kind attributes in
      check_duplicate_attributes ~operator result_kind.row_kind

(* Post-order walk: gather errors from each subtree, then add any errors
   contributed by the operator itself. [enclosing] holds the row kinds around
   [plan], innermost first, when [plan] is a subquery; names in [plan]'s
   predicates can resolve against them. *)
let rec collect_errors ~(catalog : Catalog.schema) ~enclosing (plan : Logical.t)
    : error list =
  match plan with
  | Scan { table_name; written_as = operator } -> (
      match List.assoc_opt table_name catalog.relation_kinds with
      | Some _ -> []
      | None -> [ Scan_unknown_table { operator; table_name } ])
  | Relation_literal { kind; rows } ->
      Relation_kind_check.check_relation_literal ~kind ~rows
  (* A row literal as an insert's source is checked by [Insert_check], which
     gives a [none] the table's kind, so reaching here means nothing gives it
     one. *)
  | Row_literal { attribute_values } ->
      List.filter_map
        (fun ((reference : Row.attribute_reference), value) ->
          match (value : Scalar.value) with
          | None ->
              Some
                (Row_literal_none_needs_a_type
                   { attribute = Row.format_attribute_reference reference })
          | Int64 _ | String _ | Bool _ -> None)
        attribute_values
  | Relation_type_literal _ | Row_type_literal _ | Tables -> []
  (* Evaluation reads a whole query that is an expression outside any row,
     so no names are in scope. *)
  | Expression expression ->
      check_expression ~catalog ~operator:"expression" ~scope:[] expression
      @ check_whole_query_kind ~catalog expression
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
      (* Every attribute takes the same qualifier, so two attributes collide
         exactly when they share a bare name. *)
      let repeated_attribute_errors row_kind =
        List.map
          (fun attribute ->
            Requalify_repeated_attribute { qualifier; attribute })
          (Row.repeated_bare_names row_kind)
      in
      let requalify_errors =
        match Plan_kind.derive ~catalog input with
        | Relation input_kind -> repeated_attribute_errors input_kind.row_kind
        | Row row_kind -> repeated_attribute_errors row_kind
        | (Scalar _ | Kind _) as input_kind ->
            [
              Requalify_input_wrong_rung
                { qualifier; actual = Plan_kind.rung_of input_kind };
            ]
      in
      input_errors @ requalify_errors
  | Project { input; attributes; written_as = operator } ->
      check_relation_input ~catalog ~enclosing ~operator input
        (fun input_kind -> check_project ~operator ~input_kind attributes)
  | Restrict { input; predicate; written_as = operator } ->
      check_relation_input ~catalog ~enclosing ~operator input
        (fun input_kind ->
          let scope = input_kind.row_kind :: enclosing in
          check_expression ~catalog ~operator ~scope predicate
          @ check_predicate_kind ~catalog ~operator ~scope predicate)
  | Cross_product { left; right; written_as = operator } ->
      let left_kind = Plan_kind.derive ~catalog left in
      let right_kind = Plan_kind.derive ~catalog right in
      let rung_errors : Term.kind -> error list = function
        | Relation _ -> []
        | side_kind ->
            [
              Operator_input_wrong_rung
                { operator; actual = Plan_kind.rung_of side_kind };
            ]
      in
      let shared_attribute_errors =
        match (left_kind, right_kind) with
        | Relation left_relation_kind, Relation right_relation_kind ->
            check_shared_attributes ~operator
              ~left_row_kind:left_relation_kind.row_kind
              ~right_row_kind:right_relation_kind.row_kind
        | _ -> []
      in
      collect_errors ~catalog ~enclosing left
      @ collect_errors ~catalog ~enclosing right
      @ rung_errors left_kind @ rung_errors right_kind @ shared_attribute_errors
  | Insert { table_name; source } ->
      let source_errors =
        match source with
        | Row_literal _ -> []
        | _ -> collect_errors ~catalog ~enclosing source
      in
      let rung_errors =
        match Plan_kind.derive ~catalog source with
        | Relation _ | Row _ -> []
        | source_kind ->
            [
              Insert_source_wrong_rung
                { table_name; actual = Plan_kind.rung_of source_kind };
            ]
      in
      let insert_errors =
        Insert_check.check ~catalog ~table_name ~source
          ~is_source_clean:(source_errors = [])
      in
      source_errors @ rung_errors @ insert_errors

(* The errors of [input], or else of [check_input] on its relation kind, for
   an operator, written [operator], that needs a relation input. The input's
   kind is degraded when the input has errors of its own, so nothing further
   is checked then. An input that isn't a relation is an error instead. *)
and check_relation_input ~catalog ~enclosing ~operator input check_input =
  match collect_errors ~catalog ~enclosing input with
  | _ :: _ as input_errors -> input_errors
  | [] -> (
      match Plan_kind.derive ~catalog input with
      | Relation input_kind -> check_input input_kind
      | input_kind ->
          [
            Operator_input_wrong_rung
              { operator; actual = Plan_kind.rung_of input_kind };
          ])

(* Walk [expression] once, accumulating every typecheck error it carries.
   Covers unresolved attribute references at every [Attribute] node,
   per-[Compare] kind and ordering checks, [And] / [Or] / [Not] operand-kind
   checks, [??] checks, and each subquery, checked as a plan whose enclosing
   rows are [scope]. [operator] becomes the user-facing prefix on every error
   emitted by this walk. [scope] is the row kinds names resolve against,
   innermost first. *)
and check_expression ~catalog ~operator ~scope
    (expression : Logical.t Expression.t) : error list =
  let check_expression = check_expression ~catalog ~operator ~scope in
  let check_boolean_operand = check_boolean_operand ~catalog ~operator ~scope in
  match expression with
  | Literal _ -> []
  | Attribute reference -> (
      match Row.find_in_scope scope reference with
      | Ok _ -> []
      | Error _ ->
          [
            Unresolved_attribute
              { attribute_reference = reference; scope; operator };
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
  | Default { value; default } ->
      check_expression value @ check_expression default
      @ check_default ~catalog ~operator ~scope ~value ~default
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
   attribute, of a kind comparable with [value]'s, or optional when [value] is
   [none]. The subquery must already
   be free of errors, so its kind is the real one. A [value] of unknown kind
   has been reported already, so only the attribute count is checked then. *)
and check_in_attribute ~catalog ~scope ~value subquery : error list =
  match (Plan_kind.derive_relation ~catalog subquery).row_kind with
  | [ attribute ] -> (
      match Plan_kind.expression_kind ~catalog ~scope value with
      | Of_kind value_kind
        when not (Scalar.comparable value_kind attribute.kind) ->
          [
            In_kind_mismatch
              {
                value;
                value_kind;
                attribute = attribute.name;
                attribute_kind = attribute.kind;
              };
          ]
      | Untyped_none ->
          check_compare_with_none ~operator:"in" ~comparison_operator:Equal
            ~expression:(Attribute { qualifier = None; name = attribute.name })
            attribute.kind
      | Of_kind _ | Unknown -> [])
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
