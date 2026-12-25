open Dovetail_core
open Typecheck_error

type error = Typecheck_error.t

let render = Typecheck_error.render

(* Whether an operator compares by order rather than by equality. Ordering
   operators have a meaningful result only on kinds with a natural order. An
   optional kind has none, since any place for a missing value in the order
   would be a guess. *)
let is_ordering_operator : Expression.comparison_operator -> bool = function
  | Less | Less_equal | Greater | Greater_equal -> true
  | Equal | Not_equal -> false

let is_ordered_kind : Scalar.kind -> bool = function
  | Int64 | String | Uuid -> true
  | Bool | Optional _ -> false

(* A cross product's two sides must not share an attribute: the result would
   have two attributes with the same qualifier and name, which no reference
   could tell apart. [written_as] becomes the error's user-facing prefix. *)
let check_shared_attributes ~written_as ~left_row_kind ~right_row_kind =
  match List.filter (Row.has_same_attribute left_row_kind) right_row_kind with
  | [] -> []
  | shared_attributes ->
      [
        Cross_product_shared_attributes
          {
            written_as;
            attribute_names =
              List.map Row.attribute_name_to_string shared_attributes;
          };
      ]

(* An ordering error when [comparison_operator] orders and one of [kinds]
   has no order, naming the first such kind. *)
let check_ordering ~written_as ~comparison_operator kinds : error list =
  if not (is_ordering_operator comparison_operator) then []
  else
    match List.find_opt (fun kind -> not (is_ordered_kind kind)) kinds with
    | Some kind ->
        [
          Ordering_operator_on_unordered_kind
            { written_as; comparison_operator; kind };
        ]
    | None -> []

(* Errors in comparing [none] with [expression], of kind [kind]: the
   comparison is only meaningful when [kind] is optional, and an ordering
   operator is then still an error, as for any optional kind. *)
let check_compare_with_none ~written_as ~comparison_operator ~expression kind :
    error list =
  match (kind : Scalar.kind) with
  | Optional _ -> check_ordering ~written_as ~comparison_operator [ kind ]
  | Int64 | String | Bool | Uuid ->
      [ Compare_present_with_none { written_as; expression; kind } ]

(* Errors specific to a single [Compare] node: whether the two operand
   sub-expressions' kinds can be compared, then, for an ordering operator,
   whether both kinds have an order. Reports the first side without one.
   Skips the ordering check when the mismatch error has already fired, to
   avoid noise atop noise. A [none] takes its kind from the other side, so
   that side must be optional, and two [none]s have no kind between them. *)
let check_compare ~schema ~written_as ~scope ~left ~comparison_operator ~right :
    error list =
  match
    ( Plan_kind.expression_kind ~schema ~scope left,
      Plan_kind.expression_kind ~schema ~scope right )
  with
  | Unknown, _ | _, Unknown -> []
  | Untyped_none, Untyped_none -> [ None_needs_a_type { written_as } ]
  | Untyped_none, Of_kind kind ->
      check_compare_with_none ~written_as ~comparison_operator ~expression:right
        kind
  | Of_kind kind, Untyped_none ->
      check_compare_with_none ~written_as ~comparison_operator ~expression:left
        kind
  | Of_kind left_kind, Of_kind right_kind ->
      if Scalar.comparable left_kind right_kind then
        check_ordering ~written_as ~comparison_operator
          [ left_kind; right_kind ]
      else
        [
          Compare_kind_mismatch
            { written_as; left; left_kind; right; right_kind };
        ]

(* Errors specific to a single [value ?? default] node: [value] must be
   optional, and [default] must fit it, by being of the same kind, that kind
   made optional, or [none]. A side of unknown kind has been reported
   already. *)
let check_default ~schema ~written_as ~scope ~value ~default : error list =
  match
    ( Plan_kind.expression_kind ~schema ~scope value,
      Plan_kind.expression_kind ~schema ~scope default )
  with
  | Unknown, _ | _, Unknown -> []
  | Untyped_none, _ -> [ Default_for_none { written_as } ]
  | Of_kind (Optional _), Untyped_none -> []
  | Of_kind (Optional _ as value_kind), Of_kind default_kind ->
      if Scalar.accepts ~expected:value_kind default_kind then []
      else
        [
          Default_kind_mismatch
            { written_as; value; value_kind; default; default_kind };
        ]
  | Of_kind kind, _ -> [ Default_for_present_value { written_as; value; kind } ]

(* Check that a single operand of an [And] / [Or] / [Not] node has scalar
   kind [Bool]. Emits at most one [Boolean_operand_required], or
   [None_needs_a_type] for a bare [none]. When the operand's kind cannot be
   determined, such as for an unresolved [Attribute_reference], skips the check: another
   error already covers the operand, and speculating about the missing kind
   would be noise. *)
let check_boolean_operand ~schema ~written_as ~logical_operator ~scope operand :
    error list =
  match Plan_kind.expression_kind ~schema ~scope operand with
  | Of_kind Scalar.Bool | Unknown -> []
  | Untyped_none -> [ None_needs_a_type { written_as } ]
  | Of_kind operand_kind ->
      [
        Boolean_operand_required
          { written_as; logical_operator; operand; operand_kind };
      ]

(* Check that the top expression in a predicate position has scalar kind
   [Bool]. Emits at most one error. As with {!check_boolean_operand}, an
   unknown kind skips the check. A [bool?] isn't [Bool], so it's not a
   predicate. *)
let check_predicate_kind ~schema ~written_as ~scope expression : error list =
  match Plan_kind.expression_kind ~schema ~scope expression with
  | Of_kind Scalar.Bool | Unknown -> []
  | Untyped_none -> [ None_needs_a_type { written_as } ]
  | Of_kind actual_kind ->
      [ Predicate_not_boolean { written_as; expression; actual_kind } ]

(* A whole query that is a bare [none] has nothing to give it a kind. *)
let check_whole_query_kind ~schema expression : error list =
  match Plan_kind.expression_kind ~schema ~scope:[] expression with
  | Untyped_none -> [ None_needs_a_type { written_as = "expression" } ]
  | Of_kind _ | Unknown -> []

(* Walk a projection's result attributes, [result_row_kind], left-to-right,
   emitting one [Projection_repeated_attribute] for every attribute beyond the
   first with the same qualifier and name. Checking the result rather than
   the references as written catches one attribute spelled two ways
   ([name, users.name]) and a rename onto another attribute
   ([id, name as id]), and allows one attribute under two names
   ([id, id as other]). *)
let check_duplicate_attributes ~written_as (result_row_kind : Row.kind) :
    error list =
  List.map
    (fun attribute_reference ->
      Projection_repeated_attribute { written_as; attribute_reference })
    (Repeats.find (List.map Row.reference_of_attribute result_row_kind))

(* For each attribute reference [references] holds, emit an
   [Unresolved_attribute] error when it does not resolve to exactly one
   attribute of [row_kind]. [written_as] becomes the error's user-facing
   prefix. Used for the bare attribute-reference lists projections carry. *)
let check_attribute_references ~written_as ~row_kind references : error list =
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
                 written_as;
               }))
    references

(* Errors in projecting [entries] from a relation of kind [input_kind]: each
   qualifier asked for in full must match an attribute, each attribute must
   resolve, and the result must not repeat an attribute. [written_as] becomes
   the errors' user-facing prefix. [Projection.result_kind] needs every
   reference to resolve, so the result is only checked for repeats when they
   all do. *)
let check_project ~written_as ~(input_kind : Relation.kind) entries : error list
    =
  let qualifier_errors =
    List.map
      (fun qualifier ->
        Projection_unmatched_qualifier { written_as; qualifier })
      (Projection.unmatched_qualifiers input_kind.row_kind entries)
  in
  let items = Projection.expand input_kind.row_kind entries in
  match
    qualifier_errors
    @ check_attribute_references ~written_as ~row_kind:input_kind.row_kind
        (Projection.references items)
  with
  | _ :: _ as errors -> errors
  | [] ->
      let result_kind = Projection.result_kind input_kind items in
      check_duplicate_attributes ~written_as result_kind.row_kind

(* Errors in making an index: its table and attribute must exist, and the
   attribute must not have an index already. *)
let check_create_index ~schema ~table_name ~attribute_name : error list =
  match Schema.find_declaration schema table_name with
  | None -> [ Create_index_unknown_table { table_name } ]
  | Some { kind; indexed_attributes; _ } ->
      let is_attribute =
        List.exists
          (fun (attribute : Row.attribute) -> attribute.name = attribute_name)
          kind.row_kind
      in
      if not is_attribute then
        [ Create_index_unknown_attribute { table_name; attribute_name } ]
      else if List.mem attribute_name indexed_attributes then
        [ Create_index_already_exists { table_name; attribute_name } ]
      else []

(* Post-order walk: gather errors from each subtree, then add any errors
   contributed by the operator itself. [enclosing] holds the row kinds around
   [plan], innermost first, when [plan] is a subquery; names in [plan]'s
   predicates can resolve against them. *)
let rec collect_errors ~(schema : Schema.t) ~enclosing (plan : Logical.t) :
    error list =
  match plan with
  | Scan { table_name; written_as } -> (
      match Schema.find_kind schema table_name with
      | Some _ -> []
      | None -> [ Scan_unknown_table { written_as; table_name } ])
  | Relation_literal { kind; rows } -> Relation_literal_check.check ~kind ~rows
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
                   {
                     attribute_name =
                       Row.attribute_reference_to_string reference;
                   })
          | Int64 _ | String _ | Bool _ | Uuid _ -> None)
        attribute_values
  | Relation_type_literal _ | Row_type_literal _ | Tables -> []
  (* Evaluation reads a whole query that is an expression outside any row,
     so no names are in scope. *)
  | Expression expression ->
      check_expression ~schema ~written_as:"expression" ~scope:[] expression
      @ check_whole_query_kind ~schema expression
  | Drop_table { table_name } ->
      if Option.is_some (Schema.find_kind schema table_name) then []
      else [ Drop_table_unknown_table { table_name } ]
  | Create_index { table_name; attribute_name } ->
      check_create_index ~schema ~table_name ~attribute_name
  | Type_of { input } -> collect_errors ~schema ~enclosing input
  | Create_table { table_name; source; generated_attribute } ->
      let source_errors = collect_errors ~schema ~enclosing source in
      let existing_table_errors =
        if Option.is_some (Schema.find_kind schema table_name) then
          [ Create_table_already_exists { table_name } ]
        else []
      in
      (* The new table's kind is a relation source's own kind, or the kind a
         relation type source stands for. A source with errors of its own
         has a degraded kind, so checking it would report false errors. *)
      let create_errors =
        match Plan_kind.term_kind_of ~schema source with
        | Relation new_table_kind | Kind (Relation new_table_kind) ->
            if source_errors = [] then
              New_table_check.check ~table_name
                {
                  kind = new_table_kind;
                  generated_attribute;
                  indexed_attributes = [];
                }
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
      let input_errors = collect_errors ~schema ~enclosing input in
      (* Every attribute takes the same qualifier, so two attributes collide
         exactly when they share a bare name. *)
      let repeated_attribute_errors row_kind =
        List.map
          (fun attribute_name ->
            Requalify_repeated_attribute { qualifier; attribute_name })
          (Row.repeated_bare_names row_kind)
      in
      let requalify_errors =
        match Plan_kind.term_kind_of ~schema input with
        | Relation input_kind -> repeated_attribute_errors input_kind.row_kind
        | Row row_kind -> repeated_attribute_errors row_kind
        | (Scalar _ | Kind _) as input_kind ->
            [
              Requalify_input_wrong_rung
                { qualifier; actual = Plan_kind.rung_of input_kind };
            ]
      in
      input_errors @ requalify_errors
  | Project { input; entries; written_as } ->
      check_relation_input ~schema ~enclosing ~written_as input
        (fun input_kind -> check_project ~written_as ~input_kind entries)
  | Restrict { input; predicate; written_as } ->
      check_relation_input ~schema ~enclosing ~written_as input
        (fun input_kind ->
          let scope = input_kind.row_kind :: enclosing in
          check_expression ~schema ~written_as ~scope predicate
          @ check_predicate_kind ~schema ~written_as ~scope predicate)
  | Cross_product { left; right; written_as } ->
      let left_kind = Plan_kind.term_kind_of ~schema left in
      let right_kind = Plan_kind.term_kind_of ~schema right in
      let rung_errors : Term.kind -> error list = function
        | Relation _ -> []
        | side_kind ->
            [
              Operator_input_wrong_rung
                { written_as; actual = Plan_kind.rung_of side_kind };
            ]
      in
      let shared_attribute_errors =
        match (left_kind, right_kind) with
        | Relation left_relation_kind, Relation right_relation_kind ->
            check_shared_attributes ~written_as
              ~left_row_kind:left_relation_kind.row_kind
              ~right_row_kind:right_relation_kind.row_kind
        | _ -> []
      in
      collect_errors ~schema ~enclosing left
      @ collect_errors ~schema ~enclosing right
      @ rung_errors left_kind @ rung_errors right_kind @ shared_attribute_errors
  | Insert { table_name; source } ->
      let source_errors =
        match source with
        | Row_literal _ -> []
        | _ -> collect_errors ~schema ~enclosing source
      in
      let rung_errors =
        match Plan_kind.term_kind_of ~schema source with
        | Relation _ | Row _ -> []
        | source_kind ->
            [
              Insert_source_wrong_rung
                { table_name; actual = Plan_kind.rung_of source_kind };
            ]
      in
      let insert_errors =
        Insert_check.check ~schema ~table_name ~source
          ~is_source_clean:(source_errors = [])
      in
      source_errors @ rung_errors @ insert_errors

(* The errors of [input], or else of [check_input] on its relation kind, for
   an operator, written [written_as], that needs a relation input. The input's
   kind is degraded when the input has errors of its own, so nothing further
   is checked then. An input that isn't a relation is an error instead. *)
and check_relation_input ~schema ~enclosing ~written_as input check_input =
  match collect_errors ~schema ~enclosing input with
  | _ :: _ as input_errors -> input_errors
  | [] -> (
      match Plan_kind.term_kind_of ~schema input with
      | Relation input_kind -> check_input input_kind
      | input_kind ->
          [
            Operator_input_wrong_rung
              { written_as; actual = Plan_kind.rung_of input_kind };
          ])

(* Walk [expression] once, accumulating every typecheck error it carries.
   Covers unresolved attribute references at every [Attribute_reference] node,
   per-[Compare] kind and ordering checks, [And] / [Or] / [Not] operand-kind
   checks, [??] checks, and each subquery, checked as a plan whose enclosing
   rows are [scope]. [written_as] becomes the user-facing prefix on every error
   emitted by this walk. [scope] is the row kinds names resolve against,
   innermost first. *)
and check_expression ~schema ~written_as ~scope
    (expression : Logical.t Expression.t) : error list =
  let check_expression = check_expression ~schema ~written_as ~scope in
  let check_boolean_operand =
    check_boolean_operand ~schema ~written_as ~scope
  in
  match expression with
  | Literal _ -> []
  | Attribute_reference reference -> (
      match Row.find_in_scope scope reference with
      | Ok _ -> []
      | Error _ ->
          [
            Unresolved_attribute
              { attribute_reference = reference; scope; written_as };
          ])
  | Compare { left; operator = comparison_operator; right } ->
      let left_errors = check_expression left in
      let right_errors = check_expression right in
      let compare_errors =
        check_compare ~schema ~written_as ~scope ~left ~comparison_operator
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
      @ check_default ~schema ~written_as ~scope ~value ~default
  | Exists subquery ->
      check_subquery ~schema ~enclosing:scope ~written_as:"exists" subquery
  | In { value; subquery } -> (
      let value_errors = check_expression value in
      match
        check_subquery ~schema ~enclosing:scope ~written_as:"in" subquery
      with
      | [] -> value_errors @ check_in_attribute ~schema ~scope ~value subquery
      | subquery_errors -> value_errors @ subquery_errors)
  | Only subquery -> (
      match
        check_subquery ~schema ~enclosing:scope ~written_as:"only" subquery
      with
      | [] -> check_only_attribute ~schema subquery
      | subquery_errors -> subquery_errors)

(* Errors in a [subquery] held by the function [written_as]: its own
   errors, checked with [enclosing] as the rows around it, then whether it
   yields a relation and whether it writes. *)
and check_subquery ~schema ~enclosing ~written_as subquery : error list =
  let subquery_errors = collect_errors ~schema ~enclosing subquery in
  let rung_errors =
    match Plan_kind.term_kind_of ~schema subquery with
    | Relation _ -> []
    | subquery_kind ->
        [
          Subquery_wrong_rung
            { written_as; actual = Plan_kind.rung_of subquery_kind };
        ]
  in
  let write_errors =
    match Logical.required_access subquery with
    | `Read -> []
    | `Write -> [ Subquery_writes { written_as } ]
  in
  subquery_errors @ rung_errors @ write_errors

(* Errors in what an [in] looks through: its [subquery] must have exactly one
   attribute, of a kind comparable with [value]'s, or optional when [value] is
   [none]. The subquery must already
   be free of errors, so its kind is the real one. A [value] of unknown kind
   has been reported already, so only the attribute count is checked then. *)
and check_in_attribute ~schema ~scope ~value subquery : error list =
  match (Plan_kind.relation_kind_of ~schema subquery).row_kind with
  | [ attribute ] -> (
      match Plan_kind.expression_kind ~schema ~scope value with
      | Of_kind value_kind
        when not (Scalar.comparable value_kind attribute.kind) ->
          [
            In_kind_mismatch
              {
                value;
                value_kind;
                attribute_name = attribute.name;
                attribute_kind = attribute.kind;
              };
          ]
      | Untyped_none ->
          check_compare_with_none ~written_as:"in" ~comparison_operator:Equal
            ~expression:
              (Attribute_reference { qualifier = None; name = attribute.name })
            attribute.kind
      | Of_kind _ | Unknown -> [])
  | attributes ->
      [
        Subquery_attribute_count
          { written_as = "in"; count = List.length attributes };
      ]

(* Errors in what an [only] reads its value from: its [subquery] must have
   exactly one attribute. The subquery must already be free of errors, so
   its kind is the real one. *)
and check_only_attribute ~schema subquery : error list =
  match (Plan_kind.relation_kind_of ~schema subquery).row_kind with
  | [ _ ] -> []
  | attributes ->
      [
        Subquery_attribute_count
          { written_as = "only"; count = List.length attributes };
      ]

(* One thing a query does with a stored table. *)
type table_use =
  | Read of string
  | Insert_into of string
  | Create of string
  | Index of string
  | Drop of string

(* Every use [plan] makes of a table, in its subqueries too, possibly with
   repeats. *)
let rec find_table_uses (plan : Logical.t) =
  match plan with
  | Scan { table_name; _ } -> [ Read table_name ]
  | Insert { table_name; source } ->
      Insert_into table_name :: find_table_uses source
  | Create_table { table_name; source; _ } ->
      Create table_name :: find_table_uses source
  | Create_index { table_name; _ } -> [ Index table_name ]
  | Drop_table { table_name } -> [ Drop table_name ]
  | Restrict { input; predicate; _ } ->
      find_table_uses input @ find_table_uses_in_subqueries predicate
  | Project { input; _ } | Requalify { input; _ } | Type_of { input } ->
      find_table_uses input
  | Cross_product { left; right; _ } ->
      find_table_uses left @ find_table_uses right
  | Expression expression -> find_table_uses_in_subqueries expression
  | Relation_literal _ | Row_literal _ | Relation_type_literal _
  | Row_type_literal _ | Tables ->
      []

(* Every use that the subqueries [expression] holds make of a table, possibly
   with repeats. *)
and find_table_uses_in_subqueries expression =
  List.concat_map find_table_uses (Expression.subqueries expression)

(* The errors for each insert, create, index and drop in [plan] whose table the
   query also uses elsewhere, in a way whose outcome would depend on which ran first,
   possibly with repeats. [elsewhere] is the uses the query makes outside
   [plan]. An insert's own source isn't elsewhere, since all of it is read
   before any row is written. Subqueries aren't searched for writes, since
   [check_subquery] rejects any they hold. Inserting into, indexing or
   dropping a table the schema doesn't have is reported by [collect_errors], as
   is creating a table the schema does have, so all four are skipped here. *)
let rec check_order_dependence ~schema ~elsewhere (plan : Logical.t) :
    error list =
  let is_known table_name =
    Option.is_some (Schema.find_kind schema table_name)
  in
  (* Whether the query uses a table elsewhere that [plan] indexes or drops. *)
  let is_used_elsewhere table_name =
    let is_same_table = function
      | Read other_name
      | Insert_into other_name
      | Index other_name
      | Drop other_name ->
          other_name = table_name
      (* Creating a table that exists has an error of its own. *)
      | Create _ -> false
    in
    is_known table_name && List.exists is_same_table elsewhere
  in
  match plan with
  | Insert { table_name; source } ->
      let source_errors =
        check_order_dependence ~schema
          ~elsewhere:(Insert_into table_name :: elsewhere)
          source
      in
      if is_known table_name && List.mem (Read table_name) elsewhere then
        Insert_table_read_elsewhere { table_name } :: source_errors
      else source_errors
  | Create_table { table_name; source; _ } ->
      let source_errors =
        check_order_dependence ~schema
          ~elsewhere:(Create table_name :: elsewhere)
          source
      in
      (* Any other use of a table being created is an unknown table. *)
      if (not (is_known table_name)) && List.mem (Create table_name) elsewhere
      then Create_table_used_elsewhere { table_name } :: source_errors
      else source_errors
  | Drop_table { table_name } ->
      if is_used_elsewhere table_name then
        [ Drop_table_used_elsewhere { table_name } ]
      else []
  | Create_index { table_name; _ } ->
      if is_used_elsewhere table_name then
        [ Create_index_used_elsewhere { table_name } ]
      else []
  | Cross_product { left; right; _ } ->
      check_order_dependence ~schema
        ~elsewhere:(find_table_uses right @ elsewhere)
        left
      @ check_order_dependence ~schema
          ~elsewhere:(find_table_uses left @ elsewhere)
          right
  | Restrict { input; predicate; _ } ->
      check_order_dependence ~schema
        ~elsewhere:(find_table_uses_in_subqueries predicate @ elsewhere)
        input
  | Project { input; _ } | Requalify { input; _ } | Type_of { input } ->
      check_order_dependence ~schema ~elsewhere input
  | Scan _ | Relation_literal _ | Row_literal _ | Relation_type_literal _
  | Row_type_literal _ | Expression _ | Tables ->
      []

let typecheck ~schema plan =
  match
    collect_errors ~schema ~enclosing:[] plan
    @ Repeats.remove (check_order_dependence ~schema ~elsewhere:[] plan)
  with
  | [] -> Ok plan
  | errors -> Error errors
